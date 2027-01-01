// KDE's appmenu protocol: a window names the D-Bus object that has its menu.
// A library of its own, never unloaded: clients keep their objects when the
// plugin is replaced, and a call into code that is gone would end the session.

#include "menu.h"
#include "appmenu-server.h"

#include <stdlib.h>
#include <string.h>

struct menu {
    struct wl_resource* surface; // null once it is gone
    struct wl_listener  gone;
    char *              service, *path;
    struct wl_list      link;
};

static struct wl_list    menus;
static struct wl_global* global;
static void (*changed)(struct wl_resource*, const char*, const char*);

static void tell(struct menu* menu) {
    if (changed && menu->surface)
        changed(menu->surface, menu->service ? menu->service : "", menu->path ? menu->path : "");
}

static void surface_gone(struct wl_listener* listener, void* data) {
    struct menu* menu = wl_container_of(listener, menu, gone);
    wl_list_remove(&menu->gone.link);
    menu->surface = NULL;
}

static void release(struct wl_client* client, struct wl_resource* resource) { wl_resource_destroy(resource); }

static void set_address(struct wl_client* client, struct wl_resource* resource, const char* service, const char* path) {
    struct menu* menu = wl_resource_get_user_data(resource);
    free(menu->service), free(menu->path);
    menu->service = strdup(service), menu->path = strdup(path);
    tell(menu);
}

static const struct org_kde_kwin_appmenu_interface menu_calls = {.set_address = set_address, .release = release};

static void menu_destroyed(struct wl_resource* resource) {
    struct menu* menu = wl_resource_get_user_data(resource);
    free(menu->service), free(menu->path);
    menu->service = menu->path = NULL;
    tell(menu);
    if (menu->surface)
        wl_list_remove(&menu->gone.link);
    wl_list_remove(&menu->link);
    free(menu);
}

static void create(struct wl_client* client, struct wl_resource* manager, uint32_t id, struct wl_resource* surface) {
    struct menu*        menu     = calloc(1, sizeof *menu);
    struct wl_resource* resource = menu ? wl_resource_create(client, &org_kde_kwin_appmenu_interface, wl_resource_get_version(manager), id) : NULL;
    if (!resource) {
        free(menu);
        wl_client_post_no_memory(client);
        return;
    }
    menu->surface     = surface;
    menu->gone.notify = surface_gone;
    wl_resource_add_destroy_listener(surface, &menu->gone);
    wl_list_insert(&menus, &menu->link);
    wl_resource_set_implementation(resource, &menu_calls, menu, menu_destroyed);
}

static const struct org_kde_kwin_appmenu_manager_interface manager_calls = {.create = create, .release = release};

static void bind(struct wl_client* client, void* data, uint32_t version, uint32_t id) {
    struct wl_resource* resource = wl_resource_create(client, &org_kde_kwin_appmenu_manager_interface, version, id);
    if (resource)
        wl_resource_set_implementation(resource, &manager_calls, NULL, NULL);
    else
        wl_client_post_no_memory(client);
}

static void start(struct wl_display* display) {
    if (global)
        return;
    wl_list_init(&menus);
    global = wl_global_create(display, &org_kde_kwin_appmenu_manager_interface, 2, NULL, bind);
}

static void listen(void (*callback)(struct wl_resource*, const char*, const char*)) { changed = callback; }

static void each(void (*callback)(struct wl_resource*, const char*, const char*)) {
    struct menu* menu;
    wl_list_for_each(menu, &menus, link) if (menu->surface && menu->service) callback(menu->surface, menu->service, menu->path);
}

const struct glass_menu_v1 glass_menu_v1 = {start, listen, each};
