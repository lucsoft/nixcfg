/* A scene from skwd-paper as a GdkPaintable, for the Workshop viewer.
 *
 * GTK takes no Vulkan memory, so each slot becomes a GL texture in a GL
 * context of GDK's (EXT_memory_object_fd), and each frame is read back
 * into a GdkMemoryTexture. A copy per frame is fine at preview size, and
 * reading back means the GPU is done with the slot once glReadPixels
 * returns, so it is released right away.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#include "wpebg-gtk-scene.h"
#include "wpebg-skwd.h"

#include <epoxy/gl.h>
#include <glib-unix.h>
#include <unistd.h>

typedef struct
{
  int      fd;
  int      semaphore_fd;
  guint32  width;
  guint32  height;
  guint64  size;
  GLuint   memory;
  GLuint   texture;
  GLuint   semaphore;
} Slot;

struct _WpeBgGtkScene
{
  GObject       parent_instance;

  GdkGLContext *context;
  GLuint        framebuffer;
  WpeBgSkwd    *skwd;

  Slot          slots[WPEBG_SKWD_SLOTS];
  int           pending[WPEBG_SKWD_SLOTS];
  int           n_pending;
  guint         frame_id;

  GdkTexture   *texture;
};

static void wpebg_gtk_scene_paintable_init (GdkPaintableInterface *iface);

G_DEFINE_FINAL_TYPE_WITH_CODE (WpeBgGtkScene, wpebg_gtk_scene, G_TYPE_OBJECT,
                               G_IMPLEMENT_INTERFACE (GDK_TYPE_PAINTABLE,
                                                      wpebg_gtk_scene_paintable_init))

enum
{
  SIGNAL_ERROR,
  N_SIGNALS
};

static guint signals[N_SIGNALS];

static void
clear_slot (WpeBgGtkScene *self,
            Slot          *slot)
{
  /* GL objects only exist once the context does. */
  if (self->context != NULL)
    {
      gdk_gl_context_make_current (self->context);
      if (slot->texture != 0)
        glDeleteTextures (1, &slot->texture);
      if (slot->memory != 0)
        glDeleteMemoryObjectsEXT (1, &slot->memory);
      if (slot->semaphore != 0)
        glDeleteSemaphoresEXT (1, &slot->semaphore);
    }

  g_clear_fd (&slot->fd, NULL);
  g_clear_fd (&slot->semaphore_fd, NULL);
  *slot = (Slot) { .fd = -1, .semaphore_fd = -1 };
}

static void
clear_slots (WpeBgGtkScene *self)
{
  for (int i = 0; i < WPEBG_SKWD_SLOTS; i++)
    clear_slot (self, &self->slots[i]);

  self->n_pending = 0;
}

static void
fail (WpeBgGtkScene *self,
      const char    *message)
{
  g_autofree char *copy = g_strdup (message);

  wpebg_gtk_scene_stop (self);
  g_signal_emit (self, signals[SIGNAL_ERROR], 0, copy);
}

static gboolean
import (Slot *slot)
{
  const GLint dedicated = GL_TRUE;
  GLint bound = 0;

  if (slot->texture != 0)
    return TRUE;
  if (slot->fd < 0 || slot->semaphore_fd < 0)
    return FALSE;

  while (glGetError () != GL_NO_ERROR)
    ;

  glCreateMemoryObjectsEXT (1, &slot->memory);
  glMemoryObjectParameterivEXT (slot->memory, GL_DEDICATED_MEMORY_OBJECT_EXT, &dedicated);
  glImportMemoryFdEXT (slot->memory, slot->size, GL_HANDLE_TYPE_OPAQUE_FD_EXT, slot->fd);
  slot->fd = -1; /* GL owns it now */

  glGetIntegerv (GL_TEXTURE_BINDING_2D, &bound);
  glGenTextures (1, &slot->texture);
  glBindTexture (GL_TEXTURE_2D, slot->texture);
  glTexStorageMem2DEXT (GL_TEXTURE_2D, 1, GL_RGBA8, slot->width, slot->height, slot->memory, 0);
  glBindTexture (GL_TEXTURE_2D, bound);

  glGenSemaphoresEXT (1, &slot->semaphore);
  glImportSemaphoreFdEXT (slot->semaphore, GL_HANDLE_TYPE_OPAQUE_FD_EXT, slot->semaphore_fd);
  slot->semaphore_fd = -1;

  return glGetError () == GL_NO_ERROR;
}

static gboolean
draw_frame (gpointer data)
{
  WpeBgGtkScene *self = data;
  const GLenum layout = GL_LAYOUT_GENERAL_EXT;
  g_autoptr (GBytes) bytes = NULL;
  gboolean resized;
  Slot *newest;
  guchar *pixels;

  self->frame_id = 0;
  if (self->n_pending == 0 || self->skwd == NULL)
    return G_SOURCE_REMOVE;

  gdk_gl_context_make_current (self->context);

  /* Every published frame was signalled, so each one is waited for, even
   * the ones that are skipped. */
  for (int i = 0; i < self->n_pending; i++)
    {
      Slot *slot = &self->slots[self->pending[i]];

      if (!import (slot))
        {
          fail (self, "cannot import a scene frame into GTK's GL context");
          return G_SOURCE_REMOVE;
        }
      glWaitSemaphoreEXT (slot->semaphore, 0, NULL, 1, &slot->texture, &layout);
    }

  newest = &self->slots[self->pending[self->n_pending - 1]];
  pixels = g_malloc ((gsize) newest->width * newest->height * 4);
  glBindFramebuffer (GL_FRAMEBUFFER, self->framebuffer);
  glFramebufferTexture2D (GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, newest->texture, 0);
  glPixelStorei (GL_PACK_ALIGNMENT, 4);
  glReadPixels (0, 0, newest->width, newest->height, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
  glBindFramebuffer (GL_FRAMEBUFFER, 0);
  glFinish ();

  for (int i = 0; i < self->n_pending; i++)
    wpebg_skwd_release (self->skwd, self->pending[i]);
  self->n_pending = 0;

  /* The slots are B8G8R8A8 viewed as RGBA8, so the bytes come back in
   * that order; the alpha is not meant to be seen. */
  bytes = g_bytes_new_take (pixels, (gsize) newest->width * newest->height * 4);
  resized = self->texture == NULL ||
            gdk_texture_get_width (self->texture) != (int) newest->width ||
            gdk_texture_get_height (self->texture) != (int) newest->height;
  g_clear_object (&self->texture);
  self->texture = gdk_memory_texture_new (newest->width, newest->height,
                                          GDK_MEMORY_B8G8R8X8, bytes, newest->width * 4);

  if (resized)
    gdk_paintable_invalidate_size (GDK_PAINTABLE (self));
  gdk_paintable_invalidate_contents (GDK_PAINTABLE (self));

  return G_SOURCE_REMOVE;
}

static void
on_packet (gpointer       data,
           guint8         kind,
           guint8         index,
           WpeBgSkwdSlot *info,
           int           *fd)
{
  WpeBgGtkScene *self = data;
  Slot *slot = &self->slots[index];

  switch (kind)
    {
    case WPEBG_SKWD_EPOCH:
      clear_slots (self);
      break;

    case WPEBG_SKWD_SLOT_MEMORY:
      clear_slot (self, slot);
      slot->fd = g_steal_fd (fd);
      slot->width = info->width;
      slot->height = info->height;
      slot->size = info->extra;
      break;

    case WPEBG_SKWD_SEMAPHORE:
      g_clear_fd (&slot->semaphore_fd, NULL);
      slot->semaphore_fd = g_steal_fd (fd);
      break;

    case WPEBG_SKWD_FRAME:
      if (slot->fd < 0 && slot->texture == 0)
        {
          fail (self, "the renderer sent a kind of frame the preview cannot show");
          return;
        }
      for (int i = 0; i < self->n_pending; i++)
        if (self->pending[i] == index)
          {
            fail (self, "the renderer reused a frame before it was released");
            return;
          }
      self->pending[self->n_pending++] = index;
      if (self->frame_id == 0)
        self->frame_id = g_idle_add (draw_frame, self);
      break;

    default:
      break;
    }
}

static void
on_renderer_exit (gpointer    data,
                  const char *message)
{
  fail (data, message);
}

static gboolean
ensure_context (WpeBgGtkScene *self,
                GError       **error)
{
  g_autoptr (GdkGLContext) context = NULL;

  if (self->context != NULL)
    return TRUE;

  context = gdk_display_create_gl_context (gdk_display_get_default (), error);
  if (context == NULL || !gdk_gl_context_realize (context, error))
    return FALSE;

  gdk_gl_context_make_current (context);
  if (!epoxy_has_gl_extension ("GL_EXT_memory_object_fd") ||
      !epoxy_has_gl_extension ("GL_EXT_semaphore_fd"))
    {
      g_set_error_literal (error, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED,
                           "GTK's GL context cannot import Vulkan memory");
      return FALSE;
    }

  glGenFramebuffers (1, &self->framebuffer);
  self->context = g_steal_pointer (&context);
  return TRUE;
}

/**
 * wpebg_gtk_scene_start:
 * @self: the scene
 * @argv: (array zero-terminated=1): skwd-paper's command line
 * @environment: (array zero-terminated=1) (nullable): extra NAME=value pairs
 * @error: return location for an error
 *
 * Starts the renderer; a running one is stopped first.
 *
 * Returns: whether it started
 */
gboolean
wpebg_gtk_scene_start (WpeBgGtkScene      *self,
                       const char * const *argv,
                       const char * const *environment,
                       GError            **error)
{
  guint8 device[GL_UUID_SIZE_EXT] = { 0 };
  guint8 driver[GL_UUID_SIZE_EXT] = { 0 };

  g_return_val_if_fail (WPEBG_GTK_IS_SCENE (self), FALSE);
  g_return_val_if_fail (argv != NULL && argv[0] != NULL, FALSE);

  wpebg_gtk_scene_stop (self);

  if (!ensure_context (self, error))
    return FALSE;

  /* Memory from another GPU than GTK's cannot be imported. */
  gdk_gl_context_make_current (self->context);
  glGetUnsignedBytei_vEXT (GL_DEVICE_UUID_EXT, 0, device);
  glGetUnsignedBytevEXT (GL_DRIVER_UUID_EXT, driver);

  self->skwd = wpebg_skwd_start (argv, environment, device, driver, TRUE,
                                 on_packet, on_renderer_exit, self, error);
  return self->skwd != NULL;
}

void
wpebg_gtk_scene_stop (WpeBgGtkScene *self)
{
  g_return_if_fail (WPEBG_GTK_IS_SCENE (self));

  g_clear_pointer (&self->skwd, wpebg_skwd_stop);
  g_clear_handle_id (&self->frame_id, g_source_remove);
  clear_slots (self);
}

/* ---- GdkPaintable ------------------------------------------------------ */

static void
wpebg_gtk_scene_snapshot (GdkPaintable *paintable,
                          GdkSnapshot  *snapshot,
                          double        width,
                          double        height)
{
  WpeBgGtkScene *self = WPEBG_GTK_SCENE (paintable);

  if (self->texture != NULL)
    gdk_paintable_snapshot (GDK_PAINTABLE (self->texture), snapshot, width, height);
}

static GdkPaintable *
wpebg_gtk_scene_get_current_image (GdkPaintable *paintable)
{
  WpeBgGtkScene *self = WPEBG_GTK_SCENE (paintable);

  if (self->texture != NULL)
    return g_object_ref (GDK_PAINTABLE (self->texture));

  return gdk_paintable_new_empty (0, 0);
}

static int
wpebg_gtk_scene_get_intrinsic_width (GdkPaintable *paintable)
{
  WpeBgGtkScene *self = WPEBG_GTK_SCENE (paintable);

  return self->texture != NULL ? gdk_texture_get_width (self->texture) : 0;
}

static int
wpebg_gtk_scene_get_intrinsic_height (GdkPaintable *paintable)
{
  WpeBgGtkScene *self = WPEBG_GTK_SCENE (paintable);

  return self->texture != NULL ? gdk_texture_get_height (self->texture) : 0;
}

static void
wpebg_gtk_scene_paintable_init (GdkPaintableInterface *iface)
{
  iface->snapshot = wpebg_gtk_scene_snapshot;
  iface->get_current_image = wpebg_gtk_scene_get_current_image;
  iface->get_intrinsic_width = wpebg_gtk_scene_get_intrinsic_width;
  iface->get_intrinsic_height = wpebg_gtk_scene_get_intrinsic_height;
}

/* ---- GObject ----------------------------------------------------------- */

static void
wpebg_gtk_scene_dispose (GObject *object)
{
  WpeBgGtkScene *self = WPEBG_GTK_SCENE (object);

  wpebg_gtk_scene_stop (self);
  if (self->context != NULL)
    {
      gdk_gl_context_make_current (self->context);
      glDeleteFramebuffers (1, &self->framebuffer);
      gdk_gl_context_clear_current ();
    }
  g_clear_object (&self->context);
  g_clear_object (&self->texture);

  G_OBJECT_CLASS (wpebg_gtk_scene_parent_class)->dispose (object);
}

static void
wpebg_gtk_scene_class_init (WpeBgGtkSceneClass *klass)
{
  GObjectClass *object_class = G_OBJECT_CLASS (klass);

  object_class->dispose = wpebg_gtk_scene_dispose;

  /**
   * WpeBgGtkScene::error:
   * @self: the scene
   * @message: what went wrong
   *
   * The renderer is gone; the last frame stays.
   */
  signals[SIGNAL_ERROR] =
    g_signal_new ("error",
                  G_TYPE_FROM_CLASS (klass),
                  G_SIGNAL_RUN_LAST,
                  0, NULL, NULL, NULL,
                  G_TYPE_NONE, 1, G_TYPE_STRING);
}

static void
wpebg_gtk_scene_init (WpeBgGtkScene *self)
{
  for (int i = 0; i < WPEBG_SKWD_SLOTS; i++)
    self->slots[i] = (Slot) { .fd = -1, .semaphore_fd = -1 };
}

WpeBgGtkScene *
wpebg_gtk_scene_new (void)
{
  return g_object_new (WPEBG_GTK_TYPE_SCENE, NULL);
}
