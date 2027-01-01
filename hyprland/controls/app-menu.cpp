// What the shell needs to show the menu of a window (shell/AppMenu.qml): where
// the menu is, how wide the title next to it, and when it is called for, with
// the pointer on the title or a tap on Alt. `hyprctl glassmenus` repeats what
// was sent before the shell was there.

#include <dlfcn.h>
#include <format>
#include <linux/input-event-codes.h>
#include <unordered_map>

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>

#include "app-menu.hpp"
#include "menu/menu.h"

static const struct glass_menu_v1*       menus = nullptr;
static SP<IPC::Socket1::SCommand> command;
static HANDLE                     plugin = nullptr;
static std::string                list;
static wl_resource*               wanted = nullptr;
static PHLWINDOWREF               hovered;
static std::optional<Time::steady_tp> alt; // pressed then, and nothing else since

static std::unordered_map<uintptr_t, int> titles;

static void post(const char* event, std::string data) { IPC::Socket2::sock()->postEvent({.event = event, .data = std::move(data)}); }

static std::string line(wl_resource* surface, const char* service, const char* path) {
    const auto SURFACE = CWLSurfaceResource::fromResource(surface);
    for (const auto& w : Desktop::windowState()->windows()) {
        if (SURFACE && validMapped(w) && w->backend().surface() == SURFACE)
            return std::format("{:x},{},{}", (uintptr_t)w.get(), service, path);
    }
    return "";
}

static void changed(wl_resource* surface, const char* service, const char* path) {
    if (auto text = line(surface, service, path); !text.empty())
        post("glassmenu", std::move(text));
}

static void onKey(const IKeyboard::SKeyEvent& e) {
    const bool PRESSED = e.state == WL_KEYBOARD_KEY_STATE_PRESSED;
    if (e.keycode == KEY_LEFTALT && !PRESSED && alt && Time::steadyNow() - *alt < std::chrono::milliseconds(400))
        post("glassalt", "");
    alt.reset();
    if (e.keycode == KEY_LEFTALT && PRESSED && !(g_pInputManager->getModsFromAllKBs() & ~(Input::HL_MODIFIER_ALT | Input::HL_MODIFIER_CAPS | Input::HL_MODIFIER_MOD2)))
        alt = Time::steadyNow();
}

void AppMenu::init(HANDLE handle, std::vector<CHyprSignalListener>& listeners) {
    plugin      = handle;
    auto& input = Event::bus()->m_events.input;
    listeners.emplace_back(input.keyboard.key.listen([](IKeyboard::SKeyEvent e, Event::SCallbackInfo&) { onKey(e); }));
    listeners.emplace_back(input.mouse.button.listen([](IPointer::SButtonEvent, Event::SCallbackInfo&) { alt.reset(); }));
    listeners.emplace_back(input.mouse.axis.listen([](IPointer::SAxisEvent, Event::SCallbackInfo&) { alt.reset(); }));
    // The one an earlier plugin has left, or there would be two.
    void* symbol = dlsym(RTLD_DEFAULT, "glass_menu_v1");
    if (!symbol) {
        if (void* library = dlopen(MENU, RTLD_NOW | RTLD_GLOBAL | RTLD_NODELETE))
            symbol = dlsym(library, "glass_menu_v1");
    }
    if (!symbol)
        return;
    menus = static_cast<const struct glass_menu_v1*>(symbol);
    menus->start(g_pCompositor->m_wlDisplay);
    menus->listen(changed);
    command = HyprlandAPI::registerHyprCtlCommand(handle, {.name = "glassmenus", .handler = [](const auto&) -> IPC::Socket1::SResponse {
        list.clear();
        for (const auto& [address, width] : titles)
            list += std::format("glasstitle>>{:x},{}\n", address, width);
        menus->each([](wl_resource* surface, const char* service, const char* path) {
            if (const auto TEXT = line(surface, service, path); !TEXT.empty())
                list += "glassmenu>>" + TEXT + "\n";
        });
        return list;
    }});
}

void AppMenu::exit() {
    if (menus)
        menus->listen(nullptr);
    if (command)
        HyprlandAPI::unregisterHyprCtlCommand(plugin, command);
    command.reset(), menus = nullptr, titles.clear(), hovered.reset(), alt.reset();
}

// Most name their menu before they are on the screen.
void AppMenu::opened(PHLWINDOW window) {
    if (!menus || !window->backend().surface() || !window->backend().surface()->getResource())
        return;
    wanted = window->backend().surface()->getResource()->resource();
    menus->each([](wl_resource* surface, const char* service, const char* path) {
        if (surface == wanted)
            changed(surface, service, path);
    });
}

void AppMenu::title(PHLWINDOW window, double width) {
    const auto ADDRESS = (uintptr_t)window.get();
    const int  WIDTH   = std::ceil(width);
    std::erase_if(titles, [](const auto& title) { return std::ranges::none_of(Desktop::windowState()->windows(), [&](const auto& w) { return (uintptr_t)w.get() == title.first; }); });
    if (const auto OLD = titles.find(ADDRESS); OLD != titles.end() && OLD->second == WIDTH)
        return;
    titles[ADDRESS] = WIDTH;
    post("glasstitle", std::format("{:x},{}", ADDRESS, WIDTH));
}

void AppMenu::hover(PHLWINDOW window) {
    if (hovered.lock() == window)
        return;
    hovered = window;
    post("glasshover", window ? std::format("{:x}", (uintptr_t)window.get()) : "");
}
