#pragma once
#include <hyprland/src/desktop/DesktopTypes.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>

// Floating windows cast a Gaussian shadow. Hyprland's own is darkest right at
// the edge and bends at the corners, which looks hard.
namespace Shadow {
    void add(HANDLE handle, PHLWINDOW window);
    void step(double seconds); // before a frame
    void askForNext();         // after it
    void exit();
}
