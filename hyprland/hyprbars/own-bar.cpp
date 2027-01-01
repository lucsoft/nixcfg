// Whether a window draws a title bar itself, so that it does not get a second.

#include <any>
#include <functional>
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <unordered_map>
#include <variant>
#include <vector>

// Hyprland answers every client "the compositor decorates" and keeps what the
// client asked for to itself.
#define private public
#include <hyprland/src/protocols/ServerDecorationKDE.hpp>
#include <hyprland/src/protocols/XDGDecoration.hpp>
#include <hyprland/src/protocols/XDGShell.hpp>
#include <hyprland/src/xwayland/XWayland.hpp>
#undef private
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>

#include "ownBar.hpp"

// Motif's hints are what X11 programs still use to turn decorations off.
static bool x11DrawsOwnBar(SP<CWLSurfaceResource> surface) {
    if (!g_pXWayland || !g_pXWayland->m_wm || !g_pXWayland->m_wm->getConnection())
        return false;
    const auto X11 = g_pXWayland->m_wm->windowForWayland(surface);
    if (!X11)
        return false;

    const auto CONNECTION = g_pXWayland->m_wm->getConnection();
    const auto COOKIE     = xcb_get_property(CONNECTION, 0, X11->m_xID, HYPRATOMS["_MOTIF_WM_HINTS"], XCB_ATOM_ANY, 0, 5);
    const auto REPLY      = xcb_get_property_reply(CONNECTION, COOKIE, nullptr);
    if (!REPLY)
        return false;

    bool own = false;
    if (REPLY->format == 32 && xcb_get_property_value_length(REPLY) >= 12) {
        const auto HINTS = static_cast<const uint32_t*>(xcb_get_property_value(REPLY)); // flags, functions, decorations
        own              = (HINTS[0] & 2) && HINTS[2] == 0;
    }
    free(REPLY);
    return own;
}

bool drawsOwnBar(PHLWINDOW window) {
    const auto SURFACE = window->backend().surface();
    if (!SURFACE)
        return true;

    if (window->backend().isX11())
        return window->backend().traits().suggestsNoBorder || x11DrawsOwnBar(SURFACE);

    if (const auto ROLE = dynamicPointerCast<CXDGSurfaceRole>(SURFACE->m_role); ROLE && ROLE->m_xdgSurface && ROLE->m_xdgSurface->m_toplevel) {
        const auto& DECORATIONS = PROTO::xdgDecoration->m_decorations;
        if (const auto IT = DECORATIONS.find(ROLE->m_xdgSurface->m_toplevel->m_resource->resource()); IT != DECORATIONS.end())
            return IT->second->mostRecentlyRequested == ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE;
    }
    for (const auto& DECORATION : PROTO::serverDecorationKDE->m_decos) {
        if (DECORATION->m_surf == SURFACE)
            return DECORATION->m_mostRecentlyRequested != ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER;
    }
    // It did not even ask, as GNOME's own programs do not.
    return true;
}
