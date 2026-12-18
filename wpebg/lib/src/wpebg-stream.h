/* Runs skwd-paper, which renders a Wallpaper Engine scene with Vulkan, and
 * draws the frames it hands over: GPU memory and a semaphore per slot,
 * passed through a socket, no copy.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#pragma once

#include <glib-object.h>
#include <cogl/cogl.h>

#include "wpebg-source.h"

G_BEGIN_DECLS

#define WPEBG_TYPE_STREAM (wpebg_stream_get_type ())

G_DECLARE_FINAL_TYPE (WpeBgStream, wpebg_stream, WPEBG, STREAM, GObject)

/**
 * wpebg_stream_new:
 * @context: the Shell's Cogl context, which the frames are imported into
 *
 * Returns: (transfer full): the stream
 */
WpeBgStream *wpebg_stream_new (CoglContext *context);

/**
 * wpebg_stream_start:
 * @self: the stream
 * @argv: (array zero-terminated=1): the renderer's command line; it gets
 *   the frame socket as fd 3
 * @environment: (array zero-terminated=1) (nullable): extra `NAME=value`
 *   variables for the renderer
 * @error: the place for an error
 *
 * Returns: whether the renderer started
 */
gboolean wpebg_stream_start (WpeBgStream        *self,
                             const char * const *argv,
                             const char * const *environment,
                             GError            **error);

/* Ends the renderer and lets go of its frames. */
void wpebg_stream_stop (WpeBgStream *self);

void wpebg_stream_set_playing (WpeBgStream *self,
                               gboolean     playing);

gboolean      wpebg_stream_prepare      (WpeBgStream *self);
CoglPipeline *wpebg_stream_get_pipeline (WpeBgStream *self);
float         wpebg_stream_get_aspect   (WpeBgStream *self);

G_END_DECLS
