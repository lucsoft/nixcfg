/* SPDX-License-Identifier: GPL-3.0-or-later */

#include "wpebg-source.h"

G_DEFINE_INTERFACE (WpeBgSource, wpebg_source, G_TYPE_OBJECT)

static void
wpebg_source_default_init (WpeBgSourceInterface *iface G_GNUC_UNUSED)
{
}

gboolean
wpebg_source_prepare (WpeBgSource *self)
{
  g_return_val_if_fail (WPEBG_IS_SOURCE (self), FALSE);

  return WPEBG_SOURCE_GET_IFACE (self)->prepare (self);
}

CoglPipeline *
wpebg_source_get_pipeline (WpeBgSource *self)
{
  g_return_val_if_fail (WPEBG_IS_SOURCE (self), NULL);

  return WPEBG_SOURCE_GET_IFACE (self)->get_pipeline (self);
}

float
wpebg_source_get_aspect (WpeBgSource *self)
{
  g_return_val_if_fail (WPEBG_IS_SOURCE (self), 1.0f);

  return WPEBG_SOURCE_GET_IFACE (self)->get_aspect (self);
}
