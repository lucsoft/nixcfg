// What the plugin asks the library that stays loaded; see menu.c.
#pragma once
#include <wayland-server-core.h>

#ifdef __cplusplus
extern "C" {
#endif

struct glass_menu_v1 {
    // Offers the protocol, once.
    void (*start)(struct wl_display* display);
    // Called for every change; null before the plugin goes.
    void (*listen)(void (*changed)(struct wl_resource* surface, const char* service, const char* path));
    void (*each)(void (*menu)(struct wl_resource* surface, const char* service, const char* path));
};
extern const struct glass_menu_v1 glass_menu_v1;

#ifdef __cplusplus
}
#endif
