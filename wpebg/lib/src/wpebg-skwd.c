/* skwd-paper renders into three slots of GPU memory and passes each one
 * once, with a semaphore, over a SOCK_SEQPACKET socket on the child's fd 3.
 * Packets are 32 bytes: "SKDG", a kind, a slot, a little-endian epoch, then
 * the kind's fields. A published slot stays the renderer's to avoid until
 * it is released.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#include "wpebg-skwd.h"

#include <errno.h>
#include <glib-unix.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define PACKET 32

enum
{
  KIND_RELEASE = 3,
  KIND_READY = 6,
  KIND_EPOCH_SEEN = 8,
};

struct _WpeBgSkwd
{
  GSubprocess        *process;
  GOutputStream      *control;
  GCancellable       *cancellable;
  GString            *errors;
  int                 socket;
  guint               socket_id;
  guint16             epoch;

  WpeBgSkwdPacketFunc packet_func;
  WpeBgSkwdExitFunc   exit_func;
  gpointer            data;
};

static void
clear (WpeBgSkwd *self)
{
  g_clear_object (&self->process);
  g_clear_object (&self->control);
  g_clear_object (&self->cancellable);
  g_string_free (self->errors, TRUE);
}

static WpeBgSkwd *
ref (WpeBgSkwd *self)
{
  return g_atomic_rc_box_acquire (self);
}

static void
unref (WpeBgSkwd *self)
{
  g_atomic_rc_box_release_full (self, (GDestroyNotify) clear);
}

G_DEFINE_AUTOPTR_CLEANUP_FUNC (WpeBgSkwd, unref)

static void
send_packet (WpeBgSkwd *self,
             guint8     kind,
             guint8     slot)
{
  guint8 packet[PACKET] = { 'S', 'K', 'D', 'G', kind, slot,
                            self->epoch & 0xff, self->epoch >> 8 };

  if (self->socket >= 0)
    send (self->socket, packet, sizeof packet, MSG_NOSIGNAL | MSG_DONTWAIT);
}

static guint32
read32 (const guint8 *bytes)
{
  return bytes[0] | bytes[1] << 8 | bytes[2] << 16 | (guint32) bytes[3] << 24;
}

static void
handle_packet (WpeBgSkwd    *self,
               const guint8 *packet,
               int          *fd)
{
  guint8 kind = packet[4];
  guint8 slot = packet[5];
  guint16 epoch = packet[6] | packet[7] << 8;
  WpeBgSkwdSlot info = { .fd = -1 };

  if (kind == WPEBG_SKWD_EPOCH)
    {
      self->epoch = epoch;
      send_packet (self, KIND_EPOCH_SEEN, 0);
      self->packet_func (self->data, kind, 0, NULL, fd);
      return;
    }

  if (epoch != self->epoch || kind == KIND_READY || slot >= WPEBG_SKWD_SLOTS)
    return;

  if (kind == WPEBG_SKWD_SLOT_DMABUF || kind == WPEBG_SKWD_SLOT_MEMORY)
    {
      info.width = read32 (packet + 8);
      info.height = read32 (packet + 12);
      info.stride = read32 (packet + 16);
      info.offset = read32 (packet + 20);
      info.extra = read32 (packet + 24) | (guint64) read32 (packet + 28) << 32;
    }

  if ((kind == WPEBG_SKWD_SLOT_DMABUF || kind == WPEBG_SKWD_SLOT_MEMORY ||
       kind == WPEBG_SKWD_SEMAPHORE) && *fd < 0)
    return;

  if (kind == WPEBG_SKWD_SLOT_DMABUF || kind == WPEBG_SKWD_SLOT_MEMORY ||
      kind == WPEBG_SKWD_SEMAPHORE || kind == WPEBG_SKWD_FRAME)
    self->packet_func (self->data, kind, slot, &info, fd);
}

static gboolean
on_socket (int          socket,
           GIOCondition condition G_GNUC_UNUSED,
           gpointer     data)
{
  WpeBgSkwd *self = data;
  g_autoptr (WpeBgSkwd) hold = ref (self);

  /* A packet handler may stop the stream. */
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

static void
read_errors (GObject      *source,
             GAsyncResult *result,
             gpointer      data)
{
  g_autoptr (WpeBgSkwd) self = data;
  g_autofree char *line = NULL;

  line = g_data_input_stream_read_line_finish_utf8 (G_DATA_INPUT_STREAM (source),
                                                    result, NULL, NULL);
  if (line == NULL || g_cancellable_is_cancelled (self->cancellable))
    return;

  /* The last line that says what went wrong, for the exit message. */
  if (strstr (line, "ERROR") != NULL || strstr (line, "error") != NULL)
    g_string_assign (self->errors, g_strstrip (line));

  g_data_input_stream_read_line_async (G_DATA_INPUT_STREAM (source), G_PRIORITY_LOW,
                                       self->cancellable, read_errors, ref (self));
}

static void
on_process_exit (GObject      *source,
         GAsyncResult *result,
         gpointer      data)
{
  g_autoptr (WpeBgSkwd) self = data;
  g_autofree char *message = NULL;

  if (!g_subprocess_wait_finish (G_SUBPROCESS (source), result, NULL) ||
      g_cancellable_is_cancelled (self->cancellable))
    return;

  message = g_strdup_printf ("the renderer exited%s%s",
                             self->errors->len > 0 ? ": " : "", self->errors->str);
  self->exit_func (self->data, message);
}

static void
send_pause (WpeBgSkwd *self,
            gboolean   playing)
{
  const char *line = playing ? "{\"to\":\"\",\"pause\":false}\n"
                             : "{\"to\":\"\",\"pause\":true}\n";

  if (self->control != NULL)
    g_output_stream_write_all (self->control, line, strlen (line), NULL, NULL, NULL);
}

static char *
hex (const guint8 *bytes)
{
  GString *string = g_string_sized_new (WPEBG_SKWD_UUID_SIZE * 2);

  for (int i = 0; i < WPEBG_SKWD_UUID_SIZE; i++)
    g_string_append_printf (string, "%02x", bytes[i]);

  return g_string_free (string, FALSE);
}

/* device_uuid and driver_uuid name the caller's GPU: the renderer would
 * pick one of its own (the low-power one, given the choice), and memory
 * from another GPU cannot be imported. */
WpeBgSkwd *
wpebg_skwd_start (const char * const *argv,
                  const char * const *environment,
                  const guint8       *device_uuid,
                  const guint8       *driver_uuid,
                  gboolean            playing,
                  WpeBgSkwdPacketFunc packet_func,
                  WpeBgSkwdExitFunc   exit_func,
                  gpointer            data,
                  GError            **error)
{
  g_autoptr (GSubprocessLauncher) launcher = NULL;
  g_autoptr (GDataInputStream) errors = NULL;
  WpeBgSkwd *self;
  int sockets[2];

  g_return_val_if_fail (argv != NULL && argv[0] != NULL, NULL);

  if (socketpair (AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC | SOCK_NONBLOCK, 0, sockets) != 0)
    {
      g_set_error (error, G_IO_ERROR, g_io_error_from_errno (errno),
                   "cannot create the frame socket: %s", g_strerror (errno));
      return NULL;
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
  if (device_uuid != NULL && driver_uuid != NULL)
    {
      g_autofree char *device = hex (device_uuid);
      g_autofree char *driver = hex (driver_uuid);

      g_subprocess_launcher_setenv (launcher, "SKWD_PAPER_PLASMA_DEVICE_UUID", device, TRUE);
      g_subprocess_launcher_setenv (launcher, "SKWD_PAPER_PLASMA_DRIVER_UUID", driver, TRUE);
    }
  g_subprocess_launcher_take_fd (launcher, sockets[1], 3);

  self = g_atomic_rc_box_new0 (WpeBgSkwd);
  self->socket = -1;
  self->errors = g_string_new (NULL);
  self->packet_func = packet_func;
  self->exit_func = exit_func;
  self->data = data;

  self->process = g_subprocess_launcher_spawnv (launcher, argv, error);
  if (self->process == NULL)
    {
      close (sockets[0]);
      unref (self);
      return NULL;
    }

  self->socket = sockets[0];
  self->socket_id = g_unix_fd_add (self->socket, G_IO_IN | G_IO_HUP | G_IO_ERR,
                                   on_socket, self);
  self->cancellable = g_cancellable_new ();
  self->control = g_object_ref (g_subprocess_get_stdin_pipe (self->process));

  errors = g_data_input_stream_new (g_subprocess_get_stderr_pipe (self->process));
  g_data_input_stream_read_line_async (errors, G_PRIORITY_LOW, self->cancellable,
                                       read_errors, ref (self));
  g_subprocess_wait_async (self->process, self->cancellable, on_process_exit, ref (self));

  if (!playing)
    send_pause (self, FALSE);

  return self;
}

/* Ends the renderer; no callback runs after this. */
void
wpebg_skwd_stop (WpeBgSkwd *self)
{
  if (self == NULL)
    return;

  g_cancellable_cancel (self->cancellable);
  g_subprocess_force_exit (self->process);
  g_clear_handle_id (&self->socket_id, g_source_remove);
  g_clear_fd (&self->socket, NULL);
  g_clear_object (&self->control);
  unref (self);
}

void
wpebg_skwd_release (WpeBgSkwd *self,
                    guint8     slot)
{
  send_packet (self, KIND_RELEASE, slot);
}

void
wpebg_skwd_set_playing (WpeBgSkwd *self,
                        gboolean   playing)
{
  send_pause (self, playing);
}
