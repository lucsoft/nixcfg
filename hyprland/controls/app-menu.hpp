#pragma once
#include <hyprland/src/plugins/PluginAPI.hpp>

namespace AppMenu {
    void init(HANDLE handle, std::vector<CHyprSignalListener>& listeners);
    void exit();
    void opened(PHLWINDOW window);
    // How wide the title is; a menu goes next to it. Zero without one.
    void title(PHLWINDOW window, double width);
    void hover(PHLWINDOW window);
}
