/* The process and socket half of skwd-paper's Plasma frame protocol, shared
 * by the Shell's WpeBgStream and the Workshop viewer's preview.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#pragma once

#include <gio/gio.h>

G_BEGIN_DECLS

#define WPEBG_SKWD_SLOTS 3
#define WPEBG_SKWD_UUID_SIZE 16

enum
{
  WPEBG_SKWD_SLOT_DMABUF = 1,
  WPEBG_SKWD_FRAME = 2,
  WPEBG_SKWD_SLOT_MEMORY = 4,
  WPEBG_SKWD_SEMAPHORE = 5,
  WPEBG_SKWD_EPOCH = 7,
};

typedef struct
{
  int     fd;
  guint32 width;
  guint32 height;
  guint32 stride;
  guint32 offset;
  guint64 extra; /* the allocation size, or the dma-buf's modifier */
} WpeBgSkwdSlot;

typedef struct _WpeBgSkwd WpeBgSkwd;

/* kind is one of the enum above, slot < WPEBG_SKWD_SLOTS. A slot or
 * semaphore packet hands over *fd; take it with g_steal_fd(). EPOCH means
 * every slot is gone. */
typedef void (*WpeBgSkwdPacketFunc) (gpointer       data,
                                     guint8         kind,
                                     guint8         slot,
                                     WpeBgSkwdSlot *info,
                                     int           *fd);
typedef void (*WpeBgSkwdExitFunc) (gpointer    data,
                                   const char *message);

WpeBgSkwd *wpebg_skwd_start   (const char * const *argv,
                               const char * const *environment,
                               const guint8       *device_uuid,
                               const guint8       *driver_uuid,
                               gboolean            playing,
                               WpeBgSkwdPacketFunc packet_func,
                               WpeBgSkwdExitFunc   exit_func,
                               gpointer            data,
                               GError            **error);
void       wpebg_skwd_stop    (WpeBgSkwd *self);
void       wpebg_skwd_release (WpeBgSkwd *self,
                               guint8     slot);
void       wpebg_skwd_set_playing (WpeBgSkwd *self,
                                   gboolean   playing);

G_END_DECLS
