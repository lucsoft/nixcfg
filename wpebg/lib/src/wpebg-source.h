/* What WpeBgEffect draws from: a video player or a scene stream. Each also
 * emits a "frame" signal when there is something new to draw.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#pragma once

#include <glib-object.h>
#include <cogl/cogl.h>

G_BEGIN_DECLS

#define WPEBG_TYPE_SOURCE (wpebg_source_get_type ())

G_DECLARE_INTERFACE (WpeBgSource, wpebg_source, WPEBG, SOURCE, GObject)

struct _WpeBgSourceInterface
{
  GTypeInterface parent_iface;

  gboolean      (*prepare)      (WpeBgSource *self);
  CoglPipeline *(*get_pipeline) (WpeBgSource *self);
  float         (*get_aspect)   (WpeBgSource *self);
};

/* Takes in the newest frame. Returns FALSE while there is nothing to draw
 * yet. Called while painting, with the Shell's GL context current. */
gboolean wpebg_source_prepare (WpeBgSource *self);

/**
 * wpebg_source_get_pipeline:
 * @self: the source
 *
 * Returns: (transfer none): the pipeline that draws the current frame
 */
CoglPipeline *wpebg_source_get_pipeline (WpeBgSource *self);

float wpebg_source_get_aspect (WpeBgSource *self);

G_END_DECLS
