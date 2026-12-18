/* Runs skwd-paper's Plasma presenter and draws its frames.
 *
 * skwd-paper renders into three slots of Vulkan memory and passes each one
 * once, with a semaphore, over a SOCK_SEQPACKET socket on the child's fd 3.
 * Packets are 32 bytes: "SKDG", a kind, a slot, a little-endian epoch, then
 * the kind's fields. A published slot stays the renderer's to avoid until
 * it is acknowledged, and it is acknowledged only once a fence says the
 * GPU has stopped reading it.
 *
 * Cogl cannot take GL textures from outside, so each slot's memory becomes
 * a GL texture (EXT_memory_object_fd) and that texture an EGLImage, which
 * Cogl can take. The raw GL calls run while painting, with Cogl's context
 * current, and leave the texture binding as they found it.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#define HAVE_EGL 1

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GL/gl.h>
#include <GL/glext.h>

#include "wpebg-stream.h"

#include <errno.h>
#include <fcntl.h>
#include <gio/gio.h>
#include <glib-unix.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

/* glext.h has no pointer types for GL 1.x. */
typedef void (*PFNGLGETINTEGERVPROC) (GLenum pname, GLint *data);
typedef GLenum (*PFNGLGETERRORPROC) (void);
typedef void (*PFNGLGENTEXTURESPROC) (GLsizei n, GLuint *textures);
typedef void (*PFNGLDELETETEXTURESPROC) (GLsizei n, const GLuint *textures);
typedef void (*PFNGLBINDTEXTUREPROC) (GLenum target, GLuint texture);
typedef void (*PFNGLTEXPARAMETERIPROC) (GLenum target, GLenum pname, GLint param);
typedef void (*PFNGLFLUSHPROC) (void);

#define SLOTS 3
#define PACKET 32
#define DRM_FORMAT_XRGB8888 0x34325258
#define DRM_FORMAT_MOD_INVALID G_GUINT64_CONSTANT (0x00ffffffffffffff)

enum
{
  KIND_SLOT_DMABUF = 1,
  KIND_FRAME = 2,
  KIND_RELEASE = 3,
  KIND_SLOT_MEMORY = 4,
  KIND_SEMAPHORE = 5,
  KIND_READY = 6,
  KIND_EPOCH = 7,
  KIND_EPOCH_SEEN = 8,
};

/* XRGB in memory reads as BGRA through an RGBA8 view; dma-buf imports know
 * their format and need no swap. */
#define SNIPPET_DECLARATIONS "uniform float wpebg_swap;\n"
#define SNIPPET_POST \
  "cogl_color_out = vec4 (mix (cogl_color_out.rgb, cogl_color_out.bgr, wpebg_swap), 1.0);\n"

typedef struct
{
  int          fd;
  int          semaphore_fd;
  guint32      width;
  guint32      height;
  guint32      stride;
  guint32      offset;
  guint64      extra; /* the allocation size, or the dma-buf's modifier */
  gboolean     memory_object;

  GLuint       memory;
  GLuint       texture;
  GLuint       semaphore;
  EGLImageKHR  image;
  CoglTexture *cogl;
  GLsync       retire;
} Slot;

typedef struct
{
  gboolean loaded;
  gboolean usable;

  PFNGLGETINTEGERVPROC getIntegerv;
  PFNGLGETERRORPROC getError;
  PFNGLGENTEXTURESPROC genTextures;
  PFNGLDELETETEXTURESPROC deleteTextures;
  PFNGLBINDTEXTUREPROC bindTexture;
  PFNGLTEXPARAMETERIPROC texParameteri;
  PFNGLFLUSHPROC flush;
  PFNGLFENCESYNCPROC fenceSync;
  PFNGLCLIENTWAITSYNCPROC clientWaitSync;
  PFNGLDELETESYNCPROC deleteSync;
  PFNGLCREATEMEMORYOBJECTSEXTPROC createMemoryObjects;
  PFNGLDELETEMEMORYOBJECTSEXTPROC deleteMemoryObjects;
  PFNGLMEMORYOBJECTPARAMETERIVEXTPROC memoryObjectParameteriv;
  PFNGLIMPORTMEMORYFDEXTPROC importMemoryFd;
  PFNGLTEXSTORAGEMEM2DEXTPROC texStorageMem2D;
  PFNGLGENSEMAPHORESEXTPROC genSemaphores;
  PFNGLDELETESEMAPHORESEXTPROC deleteSemaphores;
  PFNGLIMPORTSEMAPHOREFDEXTPROC importSemaphoreFd;
  PFNGLWAITSEMAPHOREEXTPROC waitSemaphore;
  PFNEGLCREATEIMAGEKHRPROC createImage;
  PFNEGLDESTROYIMAGEKHRPROC destroyImage;
  PFNGLGETUNSIGNEDBYTEVEXTPROC getUnsignedBytev;
  PFNGLGETUNSIGNEDBYTEI_VEXTPROC getUnsignedBytei_v;
} Gl;

static Gl gl;

struct _WpeBgStream
{
  GObject       parent_instance;

  CoglContext  *context;
  CoglPipeline *pipeline;
  int           swap_location;

  GSubprocess  *process;
  GOutputStream *control;
  GCancellable *cancellable;
  GString      *errors;
  gboolean      playing;

  int           socket;
  guint         socket_id;
  guint16       epoch;

  Slot          slots[SLOTS];
  int           pending[SLOTS];
  int           n_pending;
  int           current;
  float         aspect;

  EGLDisplay    display;
  EGLContext    egl_context;
  guint         retire_id;
  guint         fail_id;
};

static void wpebg_stream_source_init (WpeBgSourceInterface *iface);

G_DEFINE_FINAL_TYPE_WITH_CODE (WpeBgStream, wpebg_stream, G_TYPE_OBJECT,
                               G_IMPLEMENT_INTERFACE (WPEBG_TYPE_SOURCE,
                                                      wpebg_stream_source_init))

enum
{
  SIGNAL_FRAME,
  SIGNAL_ERROR,
  N_SIGNALS
};

static guint signals[N_SIGNALS];

static void fail (WpeBgStream *self, const char *message);

/* ---- GL --------------------------------------------------------------- */

static gboolean
load_gl (void)
{
  if (gl.loaded)
    return gl.usable;

  gl.loaded = TRUE;

#define LOAD(field, name) \
  if ((gl.field = (gpointer) eglGetProcAddress (name)) == NULL) \
    { \
      g_warning ("wpebg: %s is missing, scenes cannot be shown", name); \
      return FALSE; \
    }

  LOAD (getIntegerv, "glGetIntegerv");
  LOAD (getError, "glGetError");
  LOAD (genTextures, "glGenTextures");
  LOAD (deleteTextures, "glDeleteTextures");
  LOAD (bindTexture, "glBindTexture");
  LOAD (texParameteri, "glTexParameteri");
  LOAD (flush, "glFlush");
  LOAD (fenceSync, "glFenceSync");
  LOAD (clientWaitSync, "glClientWaitSync");
  LOAD (deleteSync, "glDeleteSync");
  LOAD (createMemoryObjects, "glCreateMemoryObjectsEXT");
  LOAD (deleteMemoryObjects, "glDeleteMemoryObjectsEXT");
  LOAD (memoryObjectParameteriv, "glMemoryObjectParameterivEXT");
  LOAD (importMemoryFd, "glImportMemoryFdEXT");
  LOAD (texStorageMem2D, "glTexStorageMem2DEXT");
  LOAD (genSemaphores, "glGenSemaphoresEXT");
  LOAD (deleteSemaphores, "glDeleteSemaphoresEXT");
  LOAD (importSemaphoreFd, "glImportSemaphoreFdEXT");
  LOAD (waitSemaphore, "glWaitSemaphoreEXT");
  LOAD (createImage, "eglCreateImageKHR");
  LOAD (destroyImage, "eglDestroyImageKHR");
  LOAD (getUnsignedBytev, "glGetUnsignedBytevEXT");
  LOAD (getUnsignedBytei_v, "glGetUnsignedBytei_vEXT");

#undef LOAD

  gl.usable = TRUE;
  return TRUE;
}

/* GL objects belong to the context they were made in; outside it they are
 * left alone rather than deleted in some other one. */
static gboolean
gl_current (WpeBgStream *self)
{
  return self->egl_context != EGL_NO_CONTEXT &&
         eglGetCurrentContext () == self->egl_context;
}

static void
clear_slot (WpeBgStream *self,
            Slot        *slot)
{
  g_clear_object (&slot->cogl);

  if (slot->image != EGL_NO_IMAGE_KHR)
    gl.destroyImage (self->display, slot->image);

  if (gl_current (self))
    {
      if (slot->retire != NULL)
        gl.deleteSync (slot->retire);
      if (slot->texture != 0)
        gl.deleteTextures (1, &slot->texture);
      if (slot->memory != 0)
        gl.deleteMemoryObjects (1, &slot->memory);
      if (slot->semaphore != 0)
        gl.deleteSemaphores (1, &slot->semaphore);
    }

  if (slot->fd >= 0)
    close (slot->fd);
  if (slot->semaphore_fd >= 0)
    close (slot->semaphore_fd);

  *slot = (Slot) { .fd = -1, .semaphore_fd = -1, .image = EGL_NO_IMAGE_KHR };
}

static void
clear_slots (WpeBgStream *self)
{
  for (int i = 0; i < SLOTS; i++)
    clear_slot (self, &self->slots[i]);

  self->n_pending = 0;
  self->current = -1;
  g_clear_handle_id (&self->retire_id, g_source_remove);
}

static gboolean
import_memory_object (WpeBgStream *self,
                      Slot        *slot)
{
  const EGLint attributes[] = { EGL_GL_TEXTURE_LEVEL_KHR, 0, EGL_NONE };
  const GLint dedicated = GL_TRUE;
  GLint bound = 0;

  if (slot->fd < 0 || slot->semaphore_fd < 0)
    return FALSE;

  while (gl.getError () != GL_NO_ERROR)
    ;

  gl.createMemoryObjects (1, &slot->memory);
  gl.memoryObjectParameteriv (slot->memory, GL_DEDICATED_MEMORY_OBJECT_EXT, &dedicated);
  gl.importMemoryFd (slot->memory, slot->extra, GL_HANDLE_TYPE_OPAQUE_FD_EXT, slot->fd);
  slot->fd = -1; /* GL owns it now */

  gl.getIntegerv (GL_TEXTURE_BINDING_2D, &bound);
  gl.genTextures (1, &slot->texture);
  gl.bindTexture (GL_TEXTURE_2D, slot->texture);
  gl.texParameteri (GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  gl.texParameteri (GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  gl.texStorageMem2D (GL_TEXTURE_2D, 1, GL_RGBA8, slot->width, slot->height,
                      slot->memory, 0);
  gl.bindTexture (GL_TEXTURE_2D, bound);

  gl.genSemaphores (1, &slot->semaphore);
  gl.importSemaphoreFd (slot->semaphore, GL_HANDLE_TYPE_OPAQUE_FD_EXT, slot->semaphore_fd);
  slot->semaphore_fd = -1;

  if (gl.getError () != GL_NO_ERROR)
    return FALSE;

  slot->image = gl.createImage (self->display, self->egl_context, EGL_GL_TEXTURE_2D_KHR,
                                (EGLClientBuffer) (uintptr_t) slot->texture, attributes);
  return slot->image != EGL_NO_IMAGE_KHR;
}

static gboolean
import_dmabuf (WpeBgStream *self,
               Slot        *slot)
{
  EGLint attributes[] = {
    EGL_WIDTH, slot->width,
    EGL_HEIGHT, slot->height,
    EGL_LINUX_DRM_FOURCC_EXT, DRM_FORMAT_XRGB8888,
    EGL_DMA_BUF_PLANE0_FD_EXT, slot->fd,
    EGL_DMA_BUF_PLANE0_OFFSET_EXT, slot->offset,
    EGL_DMA_BUF_PLANE0_PITCH_EXT, slot->stride,
    EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT, (EGLint) (slot->extra & 0xffffffff),
    EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT, (EGLint) (slot->extra >> 32),
    EGL_NONE,
  };

  if (slot->fd < 0)
    return FALSE;

  if (slot->extra == DRM_FORMAT_MOD_INVALID)
    attributes[12] = EGL_NONE;

  slot->image = gl.createImage (self->display, EGL_NO_CONTEXT, EGL_LINUX_DMA_BUF_EXT,
                                NULL, attributes);
  g_clear_fd (&slot->fd, NULL);

  return slot->image != EGL_NO_IMAGE_KHR;
}

static gboolean
import (WpeBgStream *self,
        Slot        *slot)
{
  g_autoptr (GError) error = NULL;

  if (slot->cogl != NULL)
    return TRUE;

  if (!(slot->memory_object ? import_memory_object : import_dmabuf) (self, slot))
    return FALSE;

  slot->cogl = cogl_texture_2d_new_from_egl_image (self->context,
                                                   slot->width, slot->height,
                                                   COGL_PIXEL_FORMAT_RGBA_8888_PRE,
                                                   slot->image,
                                                   COGL_EGL_IMAGE_FLAG_NO_GET_DATA,
                                                   &error);
  if (slot->cogl == NULL)
    {
      g_warning ("wpebg: cannot wrap a scene frame: %s", error->message);
      return FALSE;
    }

  return TRUE;
}

/* ---- the socket ------------------------------------------------------- */

static void
send_packet (WpeBgStream *self,
             guint8       kind,
             guint8       slot)
{
  guint8 packet[PACKET] = { 'S', 'K', 'D', 'G', kind, slot,
                            self->epoch & 0xff, self->epoch >> 8 };

  if (self->socket >= 0)
    send (self->socket, packet, sizeof packet, MSG_NOSIGNAL | MSG_DONTWAIT);
}

static gboolean check_retired (WpeBgStream *self);

static gboolean
on_retire_timeout (gpointer data)
{
  WpeBgStream *self = data;

  self->retire_id = 0;

  /* Normally the Shell's context is current on its main thread; if not,
   * the next paint looks instead. */
  if (!gl_current (self))
    {
      g_signal_emit (self, signals[SIGNAL_FRAME], 0);
      return G_SOURCE_REMOVE;
    }

  if (check_retired (self))
    self->retire_id = g_timeout_add (4, on_retire_timeout, self);

  return G_SOURCE_REMOVE;
}

/* Acknowledges every slot the GPU is done reading. Returns whether one is
 * still being read. */
static gboolean
check_retired (WpeBgStream *self)
{
  gboolean waiting = FALSE;

  for (int i = 0; i < SLOTS; i++)
    {
      Slot *slot = &self->slots[i];
      GLenum status;

      if (slot->retire == NULL)
        continue;

      status = gl.clientWaitSync (slot->retire, 0, 0);
      if (status == GL_ALREADY_SIGNALED || status == GL_CONDITION_SATISFIED)
        {
          gl.deleteSync (slot->retire);
          slot->retire = NULL;
          send_packet (self, KIND_RELEASE, i);
        }
      else
        {
          waiting = TRUE;
        }
    }

  return waiting;
}

static void
retire (WpeBgStream *self,
        int          index)
{
  Slot *slot = &self->slots[index];

  if (slot->retire == NULL)
    slot->retire = gl.fenceSync (GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
}

static guint32
read32 (const guint8 *bytes)
{
  return bytes[0] | bytes[1] << 8 | bytes[2] << 16 | (guint32) bytes[3] << 24;
}

static void
handle_packet (WpeBgStream  *self,
               const guint8 *packet,
               int          *fd)
{
  guint8 kind = packet[4];
  guint8 index = packet[5];
  guint16 epoch = packet[6] | packet[7] << 8;
  Slot *slot;

  if (kind == KIND_EPOCH)
    {
      clear_slots (self);
      self->epoch = epoch;
      send_packet (self, KIND_EPOCH_SEEN, 0);
      return;
    }

  if (epoch != self->epoch || kind == KIND_READY || index >= SLOTS)
    return;

  slot = &self->slots[index];

  switch (kind)
    {
    case KIND_SLOT_DMABUF:
    case KIND_SLOT_MEMORY:
      if (*fd < 0)
        return;
      if (index == self->current)
        self->current = -1;
      clear_slot (self, slot);
      slot->fd = g_steal_fd (fd);
      slot->width = read32 (packet + 8);
      slot->height = read32 (packet + 12);
      slot->stride = read32 (packet + 16);
      slot->offset = read32 (packet + 20);
      slot->extra = read32 (packet + 24) | (guint64) read32 (packet + 28) << 32;
      slot->memory_object = kind == KIND_SLOT_MEMORY;
      break;

    case KIND_SEMAPHORE:
      if (*fd < 0)
        return;
      g_clear_fd (&slot->semaphore_fd, NULL);
      slot->semaphore_fd = g_steal_fd (fd);
      break;

    case KIND_FRAME:
      for (int i = 0; i < self->n_pending; i++)
        if (self->pending[i] == index)
          {
            fail (self, "the renderer reused a frame before it was released");
            return;
          }
      self->pending[self->n_pending++] = index;
      g_signal_emit (self, signals[SIGNAL_FRAME], 0);
      break;

    default:
      break;
    }
}

static gboolean
on_socket (int          socket,
           GIOCondition condition G_GNUC_UNUSED,
           gpointer     data)
{
  WpeBgStream *self = data;

  for (int batch = 0; batch < 32 && self->socket == socket; batch++)
    {
      guint8 packet[PACKET];
      union {
        char buffer[CMSG_SPACE (4 * sizeof (int))];
        struct cmsghdr align;
      } control;
      struct iovec iov = { packet, sizeof packet };
      struct msghdr message = {
        .msg_iov = &iov,
        .msg_iovlen = 1,
        .msg_control = control.buffer,
        .msg_controllen = sizeof control.buffer,
      };
      ssize_t length;
      int fd = -1;

      length = recvmsg (socket, &message, MSG_DONTWAIT | MSG_CMSG_CLOEXEC);
      if (length < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR))
        return G_SOURCE_CONTINUE;

      for (struct cmsghdr *header = CMSG_FIRSTHDR (&message); header != NULL;
           header = CMSG_NXTHDR (&message, header))
        {
          if (header->cmsg_level != SOL_SOCKET || header->cmsg_type != SCM_RIGHTS)
            continue;
          for (size_t i = 0; i < (header->cmsg_len - CMSG_LEN (0)) / sizeof (int); i++)
            {
              int received;

              memcpy (&received, CMSG_DATA (header) + i * sizeof (int), sizeof received);
              if (fd < 0)
                fd = received;
              else
                close (received);
            }
        }

      if (length <= 0)
        {
          g_clear_fd (&fd, NULL);
          self->socket_id = 0;
          return G_SOURCE_REMOVE; /* the exit handler reports why */
        }

      if (length == PACKET && memcmp (packet, "SKDG", 4) == 0 &&
          !(message.msg_flags & (MSG_TRUNC | MSG_CTRUNC)))
        handle_packet (self, packet, &fd);

      g_clear_fd (&fd, NULL);
    }

  return G_SOURCE_CONTINUE;
}

/* ---- the process ------------------------------------------------------ */

static void
read_errors (GObject      *source,
             GAsyncResult *result,
             gpointer      data)
{
  g_autoptr (WpeBgStream) self = data;
  g_autofree char *line = NULL;

  line = g_data_input_stream_read_line_finish_utf8 (G_DATA_INPUT_STREAM (source),
                                                    result, NULL, NULL);
  if (line == NULL)
    return;

  /* The last line that says what went wrong, for the error signal. */
  if (strstr (line, "ERROR") != NULL || strstr (line, "error") != NULL)
    g_string_assign (self->errors, g_strstrip (line));

  g_data_input_stream_read_line_async (G_DATA_INPUT_STREAM (source), G_PRIORITY_LOW,
                                       self->cancellable, read_errors,
                                       g_object_ref (self));
}

static void
on_renderer_exit (GObject      *source,
         GAsyncResult *result,
         gpointer      data)
{
  g_autoptr (WpeBgStream) self = data;
  g_autofree char *message = NULL;

  if (!g_subprocess_wait_finish (G_SUBPROCESS (source), result, NULL) ||
      self->process != G_SUBPROCESS (source))
    return;

  message = g_strdup_printf ("the renderer exited%s%s",
                             self->errors->len > 0 ? ": " : "", self->errors->str);
  fail (self, message);
}

static void
send_pause (WpeBgStream *self)
{
  const char *line = self->playing ? "{\"to\":\"\",\"pause\":false}\n"
                                   : "{\"to\":\"\",\"pause\":true}\n";

  if (self->control != NULL)
    g_output_stream_write_all (self->control, line, strlen (line), NULL, NULL, NULL);
}

static void
fail (WpeBgStream *self,
      const char  *message)
{
  g_autofree char *copy = g_strdup (message);

  wpebg_stream_stop (self);
  g_signal_emit (self, signals[SIGNAL_ERROR], 0, copy);
}

static char *
hex (const guint8 *bytes)
{
  GString *string = g_string_sized_new (GL_UUID_SIZE_EXT * 2);

  for (int i = 0; i < GL_UUID_SIZE_EXT; i++)
    g_string_append_printf (string, "%02x", bytes[i]);

  return g_string_free (string, FALSE);
}

/* The renderer picks a GPU of its own (the low-power one, given the
 * choice), and memory from another GPU than the Shell's cannot be
 * imported. Its Plasma presenter takes the device to use from these. */
static void
set_device (GSubprocessLauncher *launcher)
{
  guint8 device[GL_UUID_SIZE_EXT] = { 0 };
  guint8 driver[GL_UUID_SIZE_EXT] = { 0 };
  g_autofree char *device_hex = NULL;
  g_autofree char *driver_hex = NULL;

  if (eglGetCurrentContext () == EGL_NO_CONTEXT)
    {
      g_warning ("wpebg: no GL context to name the GPU; the renderer picks one itself");
      return;
    }

  while (gl.getError () != GL_NO_ERROR)
    ;
  gl.getUnsignedBytei_v (GL_DEVICE_UUID_EXT, 0, device);
  gl.getUnsignedBytev (GL_DRIVER_UUID_EXT, driver);
  if (gl.getError () != GL_NO_ERROR)
    return;

  device_hex = hex (device);
  driver_hex = hex (driver);
  g_subprocess_launcher_setenv (launcher, "SKWD_PAPER_PLASMA_DEVICE_UUID", device_hex, TRUE);
  g_subprocess_launcher_setenv (launcher, "SKWD_PAPER_PLASMA_DRIVER_UUID", driver_hex, TRUE);
}

gboolean
wpebg_stream_start (WpeBgStream        *self,
                    const char * const *argv,
                    const char * const *environment,
                    GError            **error)
{
  g_autoptr (GSubprocessLauncher) launcher = NULL;
  g_autoptr (GDataInputStream) errors = NULL;
  int sockets[2];

  g_return_val_if_fail (WPEBG_IS_STREAM (self), FALSE);
  g_return_val_if_fail (argv != NULL && argv[0] != NULL, FALSE);

  wpebg_stream_stop (self);

  if (!load_gl ())
    {
      g_set_error_literal (error, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED,
                           "the GL context cannot import Vulkan memory");
      return FALSE;
    }

  if (socketpair (AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC | SOCK_NONBLOCK, 0, sockets) != 0)
    {
      g_set_error (error, G_IO_ERROR, g_io_error_from_errno (errno),
                   "cannot create the frame socket: %s", g_strerror (errno));
      return FALSE;
    }

  launcher = g_subprocess_launcher_new (G_SUBPROCESS_FLAGS_STDIN_PIPE |
                                        G_SUBPROCESS_FLAGS_STDOUT_SILENCE |
                                        G_SUBPROCESS_FLAGS_STDERR_PIPE);
  for (const char * const *entry = environment; entry != NULL && *entry != NULL; entry++)
    {
      g_auto (GStrv) pair = g_strsplit (*entry, "=", 2);

      if (pair[0] != NULL && pair[1] != NULL)
        g_subprocess_launcher_setenv (launcher, pair[0], pair[1], TRUE);
    }
  g_subprocess_launcher_setenv (launcher, "SKWD_PAPER_PLASMA_GPU_STREAM", "1", TRUE);
  set_device (launcher);
  g_subprocess_launcher_take_fd (launcher, sockets[1], 3);

  self->process = g_subprocess_launcher_spawnv (launcher, argv, error);
  if (self->process == NULL)
    {
      close (sockets[0]);
      return FALSE;
    }

  self->socket = sockets[0];
  self->socket_id = g_unix_fd_add (self->socket, G_IO_IN | G_IO_HUP | G_IO_ERR,
                                   on_socket, self);
  self->epoch = 0;
  self->cancellable = g_cancellable_new ();
  self->control = g_object_ref (g_subprocess_get_stdin_pipe (self->process));
  g_string_truncate (self->errors, 0);

  errors = g_data_input_stream_new (g_subprocess_get_stderr_pipe (self->process));
  g_data_input_stream_read_line_async (errors, G_PRIORITY_LOW, self->cancellable,
                                       read_errors, g_object_ref (self));
  g_subprocess_wait_async (self->process, self->cancellable, on_renderer_exit,
                           g_object_ref (self));

  if (!self->playing)
    send_pause (self);

  return TRUE;
}

void
wpebg_stream_stop (WpeBgStream *self)
{
  g_return_if_fail (WPEBG_IS_STREAM (self));

  g_cancellable_cancel (self->cancellable);
  g_clear_object (&self->cancellable);
  g_clear_object (&self->control);

  if (self->process != NULL)
    {
      g_subprocess_force_exit (self->process);
      g_clear_object (&self->process);
    }

  g_clear_handle_id (&self->socket_id, g_source_remove);
  g_clear_fd (&self->socket, NULL);

  clear_slots (self);
}

void
wpebg_stream_set_playing (WpeBgStream *self,
                          gboolean     playing)
{
  g_return_if_fail (WPEBG_IS_STREAM (self));

  playing = !!playing;
  if (playing == self->playing)
    return;

  self->playing = playing;
  send_pause (self);
}

static gboolean
on_import_failed (gpointer data)
{
  WpeBgStream *self = data;

  self->fail_id = 0;
  fail (self, "cannot import a scene frame into the Shell's GL context");

  return G_SOURCE_REMOVE;
}

gboolean
wpebg_stream_prepare (WpeBgStream *self)
{
  int newest;

  g_return_val_if_fail (WPEBG_IS_STREAM (self), FALSE);

  if (self->n_pending == 0 && self->current < 0)
    return FALSE;

  if (self->egl_context == EGL_NO_CONTEXT)
    {
      self->display = eglGetCurrentDisplay ();
      self->egl_context = eglGetCurrentContext ();
    }
  if (!gl_current (self))
    return self->current >= 0;

  check_retired (self);

  if (self->n_pending == 0)
    return self->current >= 0;

  for (int i = 0; i < self->n_pending; i++)
    {
      Slot *slot = &self->slots[self->pending[i]];
      const GLenum layout = GL_LAYOUT_GENERAL_EXT;

      if (!import (self, slot))
        {
          /* Not from inside a paint. */
          self->n_pending = 0;
          if (self->fail_id == 0)
            self->fail_id = g_idle_add (on_import_failed, self);
          return self->current >= 0;
        }

      if (slot->semaphore != 0)
        gl.waitSemaphore (slot->semaphore, 0, NULL, 1, &slot->texture, &layout);
    }

  newest = self->pending[self->n_pending - 1];
  for (int i = 0; i < self->n_pending - 1; i++)
    retire (self, self->pending[i]);
  if (self->current >= 0 && self->current != newest)
    retire (self, self->current);
  self->n_pending = 0;

  self->current = newest;
  cogl_pipeline_set_layer_texture (self->pipeline, 0, self->slots[newest].cogl);
  cogl_pipeline_set_uniform_1f (self->pipeline, self->swap_location,
                                self->slots[newest].memory_object ? 1.0f : 0.0f);
  self->aspect = (float) self->slots[newest].width / self->slots[newest].height;

  gl.flush ();

  /* The renderer needs a released slot for its next frame, and nothing
   * else would look before the next one arrives. */
  if (self->retire_id == 0)
    self->retire_id = g_timeout_add (4, on_retire_timeout, self);

  return TRUE;
}

/**
 * wpebg_stream_get_pipeline:
 * @self: the stream
 *
 * Returns: (transfer none): the pipeline that draws the current frame
 */
CoglPipeline *
wpebg_stream_get_pipeline (WpeBgStream *self)
{
  g_return_val_if_fail (WPEBG_IS_STREAM (self), NULL);

  return self->pipeline;
}

float
wpebg_stream_get_aspect (WpeBgStream *self)
{
  g_return_val_if_fail (WPEBG_IS_STREAM (self), 1.0f);

  return self->aspect;
}

/* ---- GObject ---------------------------------------------------------- */

static void
wpebg_stream_dispose (GObject *object)
{
  WpeBgStream *self = WPEBG_STREAM (object);

  wpebg_stream_stop (self);
  g_clear_handle_id (&self->fail_id, g_source_remove);
  g_clear_object (&self->pipeline);

  G_OBJECT_CLASS (wpebg_stream_parent_class)->dispose (object);
}

static void
wpebg_stream_finalize (GObject *object)
{
  WpeBgStream *self = WPEBG_STREAM (object);

  g_string_free (self->errors, TRUE);

  G_OBJECT_CLASS (wpebg_stream_parent_class)->finalize (object);
}

static void
wpebg_stream_class_init (WpeBgStreamClass *klass)
{
  GObjectClass *object_class = G_OBJECT_CLASS (klass);

  object_class->dispose = wpebg_stream_dispose;
  object_class->finalize = wpebg_stream_finalize;

  /**
   * WpeBgStream::frame:
   * @self: the stream
   *
   * A new frame is waiting to be drawn.
   */
  signals[SIGNAL_FRAME] =
    g_signal_new ("frame",
                  G_TYPE_FROM_CLASS (klass),
                  G_SIGNAL_RUN_LAST,
                  0, NULL, NULL, NULL,
                  G_TYPE_NONE, 0);

  /**
   * WpeBgStream::error:
   * @self: the stream
   * @message: what went wrong
   *
   * The renderer is gone, and so are its frames.
   */
  signals[SIGNAL_ERROR] =
    g_signal_new ("error",
                  G_TYPE_FROM_CLASS (klass),
                  G_SIGNAL_RUN_LAST,
                  0, NULL, NULL, NULL,
                  G_TYPE_NONE, 1, G_TYPE_STRING);
}

static void
wpebg_stream_init (WpeBgStream *self)
{
  self->socket = -1;
  self->current = -1;
  self->playing = TRUE;
  self->aspect = 16.0f / 9.0f;
  self->errors = g_string_new (NULL);
  self->display = EGL_NO_DISPLAY;
  self->egl_context = EGL_NO_CONTEXT;

  for (int i = 0; i < SLOTS; i++)
    self->slots[i] = (Slot) { .fd = -1, .semaphore_fd = -1, .image = EGL_NO_IMAGE_KHR };
}

static void
wpebg_stream_source_init (WpeBgSourceInterface *iface)
{
  iface->prepare = (gboolean (*) (WpeBgSource *)) wpebg_stream_prepare;
  iface->get_pipeline = (CoglPipeline *(*) (WpeBgSource *)) wpebg_stream_get_pipeline;
  iface->get_aspect = (float (*) (WpeBgSource *)) wpebg_stream_get_aspect;
}

WpeBgStream *
wpebg_stream_new (CoglContext *context)
{
  WpeBgStream *self;
  CoglSnippet *snippet;

  g_return_val_if_fail (context != NULL, NULL);

  self = g_object_new (WPEBG_TYPE_STREAM, NULL);
  self->context = context;

  self->pipeline = cogl_pipeline_new (context);
  snippet = cogl_snippet_new (COGL_SNIPPET_HOOK_FRAGMENT, SNIPPET_DECLARATIONS, SNIPPET_POST);
  cogl_pipeline_add_snippet (self->pipeline, snippet);
  g_object_unref (snippet);
  self->swap_location = cogl_pipeline_get_uniform_location (self->pipeline, "wpebg_swap");
  cogl_pipeline_set_layer_filters (self->pipeline, 0,
                                   COGL_PIPELINE_FILTER_LINEAR,
                                   COGL_PIPELINE_FILTER_LINEAR);
  cogl_pipeline_set_layer_wrap_mode (self->pipeline, 0,
                                     COGL_PIPELINE_WRAP_MODE_CLAMP_TO_EDGE);

  return self;
}
