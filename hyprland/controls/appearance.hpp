#pragma once

#include <functional>

// The system's light or dark style, the one apps follow too: told once at the
// start and again whenever it changes.
namespace Appearance {
    void init(std::function<void(bool light)> tell);
    void exit();
}
