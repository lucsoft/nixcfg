/* SPDX-License-Identifier: GPL-3.0-or-later */

#pragma once

#include <gtk/gtk.h>

G_BEGIN_DECLS

#define WPEBG_GTK_TYPE_SCENE (wpebg_gtk_scene_get_type ())

G_DECLARE_FINAL_TYPE (WpeBgGtkScene, wpebg_gtk_scene, WPEBG_GTK, SCENE, GObject)

WpeBgGtkScene *wpebg_gtk_scene_new   (void);
gboolean       wpebg_gtk_scene_start (WpeBgGtkScene      *self,
                                      const char * const *argv,
                                      const char * const *environment,
                                      GError            **error);
void           wpebg_gtk_scene_stop  (WpeBgGtkScene      *self);

G_END_DECLS
