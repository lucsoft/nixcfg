#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <format>
#include <optional>
#include <ranges>
#include <string>
#include <vector>

#include <GLES3/gl32.h>
#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/config/shared/actions/ConfigActions.hpp>
#include <hyprland/src/desktop/rule/windowRule/WindowRuleApplicator.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/ViewHitTester.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/LayerSurface.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/desktop/view/window/WindowMetadata.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/supplementary/DragController.hpp>
#include <hyprland/src/layout/target/WindowTarget.hpp>
#include <hyprland/src/managers/SeatManager.hpp>
#include <hyprland/src/managers/SessionLockManager.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/pointer/cursor/CursorShapeOverrideController.hpp>
#include <hyprland/src/protocols/LayerShell.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/WindowRenderPresentation.hpp>
#include <hyprland/src/render/decorations/IHyprWindowDecoration.hpp>
#include <hyprland/src/render/gl/GLFramebuffer.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>
#include <hyprland/src/state/MonitorState.hpp>

#include "app-menu.hpp"
#include "appearance.hpp"
#include "ownBar.hpp"
#include "shadow.hpp"

using namespace Render::GL;

// Logical pixels. The width puts the outer buttons in the middle of the round ends.
constexpr double SMALL = 22, LARGE = 36, STEP = 34, WIDTH = 2 * STEP + LARGE, MARGIN = 16;
constexpr double GAP = 9;      // what a tiled window leaves free above it
constexpr double FREE = 3;     // between the glass and the top of the screen
constexpr int    FONT = 11;
constexpr auto   PASS = "GlassControls";

using std::lerp;

enum eButton { FLOAT, FULL, CLOSE, TITLE, NONE };

struct SSpring {
    double response, damping, value = 0, speed = 0, target = 0;

    void   step(double dt) {
        const double W = 2 * M_PI / response;
        speed += ((target - value) * W * W - speed * 2 * damping * W) * dt;
        value += speed * dt;
    }
    bool settle() {
        if (std::abs(target - value) > .002 || std::abs(speed) > .02)
            return false;
        value = target, speed = 0;
        return true;
    }
    double clamped() const { return std::clamp(value, 0., 1.); }
};

struct SSprings {
    SSpring size{.36, .74}, grow{.30, .62}, press{.16, .70}, spot{.24, .86}, lit{.22, 1}, red{.20, 1}, leanX{.16, 1}, leanY{.16, 1};
    auto    all() { return std::array{&size, &grow, &press, &spot, &lit, &red, &leanX, &leanY}; }
};

class CControls;

struct SState {
    HANDLE                           handle = nullptr;
    std::vector<WP<CControls>>       all;
    std::vector<CHyprSignalListener> listeners;

    SP<CShader>                      shader;
    SP<Render::IFramebuffer>         copy;
    bool                             broken = false;

    Vector2D                         mouse;
    int                              held = 0; // buttons that went to somebody else
    std::optional<uint32_t>          taken;    // the button that came to us
    WP<CControls>                    pressed;
    eButton                          pressedButton = NONE;
    Vector2D                         pressedAt;
    bool                             mayDrag = false, dragging = false, over = false;
    PHLWINDOWREF                     clicked;
    Time::steady_tp                  clickedAt, stepped;
    SSpring                          day{.40, 1}; // 0 in the dark style, 1 in the light one
    bool                             dawning = false;
};
static UP<SState> g;

static GLuint fb(const SP<Render::IFramebuffer>& framebuffer) { return dynamic_cast<CGLFramebuffer*>(framebuffer.get())->getFBID(); }

static bool fullscreen(PHLWINDOW w) { return Fullscreen::controller()->getFullscreenModes(w).internal == Fullscreen::FSMODE_FULLSCREEN; }

class CControls : public IHyprWindowDecoration {
  public:
    CControls(PHLWINDOW w) : IHyprWindowDecoration(w), m_window(w) { update(); }
    ~CControls() override {
        if (g)
            std::erase_if(g->all, [this](const auto& o) { return !o || o.get() == this; });
    }

    // Not room that is taken, but what has to be redrawn when the window moves.
    SDecorationPositioningInfo getPositioningInfo() override {
        SDecorationPositioningInfo info;
        info.policy         = DECORATION_POSITION_ABSOLUTE;
        info.desiredExtents = {{20, 64}, {34, 0}};
        return info;
    }
    void                       onPositioningReply(const SDecorationPositioningReply&) override {}
    eDecorationType            getDecorationType() override { return DECORATION_CUSTOM; }
    eDecorationLayer           getDecorationLayer() override { return DECORATION_LAYER_OVER; }
    uint64_t                   getDecorationFlags() override { return DECORATION_NON_SOLID; }
    std::string                getDisplayName() override { return PASS; }
    void                       updateWindow(PHLWINDOW) override {}
    void                       draw(Render::CRenderContext& ctx, PHLMONITOR monitor, const float& a, const Render::SWindowRenderPresentation& presentation) override;

    void                       damageEntire() override {
        if (hidden())
            return;
        g_pHyprRenderer->damageBox(bounds(false).translate(offset()));
        if (m_titleWidth > 0)
            g_pHyprRenderer->damageBox(bounds(true).translate(offset()));
    }

    // Asks the X server, so not on every frame.
    void update() {
        const auto W = m_window.lock();
        m_own        = !W || drawsOwnBar(W);
    }

    PHLWINDOW window() const { return m_window.lock(); }
    bool      own() const { return m_own; }

    bool      hidden() const {
        const auto W = window();
        return m_own || !validMapped(W) || W->isHidden() || !W->m_ruleApplicator->decorate().valueOrDefault() || fullscreen(W) || box().w < WIDTH + 2 * MARGIN;
    }

    CBox     box() const { return window()->getWindowMainSurfaceBox(); }

    Vector2D offset() const {
        const auto W = window();
        const bool PINNED = bool(W->m_state & Desktop::View::WINDOW_STATE_PINNED);
        return (W->m_workspace && !PINNED ? W->m_workspace->m_renderOffset->value() : Vector2D{}) + W->presentation().floatingOffset();
    }

    // The glass sits on the edge, but stays on the screen and off the tile above.
    double middle(double height) const {
        const auto W       = window();
        const auto BOX     = box();
        const auto MONITOR = W->m_monitor.lock();
        double     top     = MONITOR ? MONITOR->m_position.y + FREE - 1 : -INFINITY;
        if (!W->isFloating())
            top = std::max(top, BOX.y - GAP);
        return std::max(BOX.y, top + height / 2);
    }

    // Everything that is ever drawn, whatever the springs are at.
    CBox bounds(bool title) const {
        const auto   BOX  = box();
        const double HIGH = middle(SMALL), LOW = middle(LARGE * 1.1);
        if (title)
            return CBox{BOX.x + MARGIN, HIGH - SMALL / 2, m_titleWidth, SMALL}.expand(18);
        const double RIGHT = BOX.x + BOX.w - MARGIN;
        return CBox{RIGHT - WIDTH * 1.1, HIGH - LARGE * .55, WIDTH * 1.15, LARGE * 1.1 + LOW - HIGH}.expand(42);
    }

    struct SPill {
        Vector2D middle;
        double   width, height, zoom;
    };
    SPill pill() const {
        const auto   BOX  = box();
        const double REST = lerp(SMALL / LARGE, 1, m_springs.size.value);
        const double ZOOM = REST * (1 + .07 * std::max(0., m_springs.grow.value) + .015 * std::max(0., m_springs.press.value));
        return {{BOX.x + BOX.w - MARGIN - WIDTH * REST / 2 + m_springs.leanX.value * 5, middle(LARGE * ZOOM) + m_springs.leanY.value * 2.5}, WIDTH * ZOOM, LARGE * ZOOM, ZOOM};
    }

    eButton buttonAt(Vector2D p) const {
        p = p - offset();
        const auto PILL = pill();
        if (std::abs(p.x - PILL.middle.x) < PILL.width / 2 + 4 && std::abs(p.y - PILL.middle.y) < PILL.height / 2 + 4)
            return eButton(std::clamp(int(std::floor((p.x - PILL.middle.x) / (STEP * PILL.zoom) + 1.5)), 0, 2));
        const auto BOX = box();
        if (m_titleWidth > 0 && CBox{BOX.x + MARGIN, middle(SMALL) - SMALL / 2, m_titleWidth, SMALL}.containsPoint(p))
            return TITLE;
        return NONE;
    }

    void aim(eButton button, bool pressed) {
        auto&      s       = m_springs;
        const bool OVER    = button < TITLE, HOT = OVER && s.size.value > .5;
        s.size.target      = OVER;
        s.grow.target      = HOT;
        s.press.target     = pressed && OVER;
        s.lit.target       = HOT;
        s.red.target       = HOT && button == CLOSE;
        s.leanX.target     = 0;
        s.leanY.target     = 0;
        if (HOT) {
            const auto P   = g->mouse - offset();
            const auto BOX = box();
            s.leanX.target = std::clamp((P.x - (BOX.x + BOX.w - MARGIN - WIDTH / 2)) / WIDTH, -.5, .5);
            s.leanY.target = std::clamp((P.y - middle(LARGE)) / LARGE, -.5, .5);
            s.spot.target  = button - 1;
            if (s.lit.value < .05)
                s.spot.value = s.spot.target, s.spot.speed = 0;
        }
        if (!std::ranges::all_of(s.all(), [](auto* spring) { return spring->settle(); }))
            m_moving = true;
    }

    bool step(double dt) {
        if (!m_moving)
            return false;
        const int N = std::max(1, int(std::ceil(dt * 1000)));
        for (auto* spring : m_springs.all())
            for (int i = 0; i < N; i++)
                spring->step(dt / N);
        m_moving = !std::ranges::all_of(m_springs.all(), [](auto* spring) { return spring->settle(); });
        return true;
    }

    void updateTitle(double scale);
    void render(Render::CRenderContext& ctx, bool title, CBox quad, Vector2D shift, float a);

    bool m_moving = false;
    CBox m_told;

  private:
    PHLWINDOWREF         m_window;
    bool                 m_own = false;
    SSprings             m_springs;
    SP<Render::ITexture> m_title;
    std::string          m_titleText;
    double               m_titleScale = 0, m_titleFull = 0, m_titleRoom = 0, m_titleWidth = 0;
};

class CElement : public IPassElement {
  public:
    CElement(WP<CControls> controls, bool title, CBox box, Vector2D shift, float a) : m_controls(controls), m_title(title), m_box(box), m_shift(shift), m_alpha(a) {}

    std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
        if (m_controls && m_controls->window())
            m_controls->render(ctx, m_title, m_box, m_shift, m_alpha);
        return {};
    }
    // Whatever changes behind the glass redraws all of it, and it is not skipped
    // as covered: the lens reaches a few pixels further than it looks.
    bool                needsLiveBlur(Render::CRenderContext&) override { return true; }
    bool                needsPrecomputeBlur(Render::CRenderContext&) override { return false; }
    const char*         passName() override { return PASS; }
    ePassElementType    type() override { return EK_CUSTOM; }
    std::optional<CBox> boundingBox(Render::CRenderContext&) override { return m_box; }

  private:
    WP<CControls> m_controls;
    bool          m_title;
    CBox          m_box;
    Vector2D      m_shift;
    float         m_alpha;
};

void CControls::draw(Render::CRenderContext& ctx, PHLMONITOR monitor, const float& a, const Render::SWindowRenderPresentation& presentation) {
    if (!g || g->broken || hidden())
        return;
    updateTitle(monitor->m_scale);
    const auto SELF  = dynamicPointerCast<CControls>(self());
    const auto SHIFT = presentation.workspaceOffset + presentation.floatingOffset - monitor->m_position;
    for (const bool TITLE_ : {false, true}) {
        if (TITLE_ && m_titleWidth <= 0)
            continue;
        g_pHyprRenderer->addPassElement(ctx, makeUnique<CElement>(SELF, TITLE_, bounds(TITLE_).translate(SHIFT).round(), SHIFT, a));
    }
}

void CControls::updateTitle(double scale) {
    const auto   W    = window();
    const auto&  TEXT = W->metadata().title();
    // The size it is going to have: no new text on every frame of an animation.
    const double ROOM = W->size(Desktop::View::IGeometric::GEOMETRIC_GOAL).x - 2 * MARGIN - WIDTH - 12 - 20;
    if (TEXT == m_titleText && scale == m_titleScale && (ROOM == m_titleRoom || (m_titleFull <= ROOM && m_titleFull <= m_titleRoom)))
        return;

    if (m_titleWidth > 0)
        g_pHyprRenderer->damageBox(bounds(true).translate(offset()));
    const auto RENDER = [&](int width) { return g_pHyprRenderer->renderText(TEXT, CHyprColor{1, 1, 1, 1}, std::round(FONT * scale), false, "Adwaita Sans", width, 700); };
    if (TEXT != m_titleText || scale != m_titleScale || !m_title) {
        m_title     = TEXT.empty() ? nullptr : RENDER(0);
        m_titleFull = m_title ? m_title->m_size.x / scale : 0;
    }
    if (m_title && ROOM >= 30 && (m_titleFull > ROOM || m_titleFull != m_title->m_size.x / scale))
        m_title = RENDER(m_titleFull > ROOM ? int(ROOM * scale) : 0);
    m_titleText = TEXT, m_titleScale = scale, m_titleRoom = ROOM;
    m_titleWidth = m_title && ROOM >= 30 ? m_title->m_size.x / scale + 20 : 0;
    AppMenu::title(W, m_titleWidth);
    if (m_titleWidth > 0)
        g_pHyprRenderer->damageBox(bounds(true).translate(offset()));
}

void CControls::render(Render::CRenderContext& ctx, bool title, CBox quad, Vector2D shift, float a) {
    auto&      data   = ctx.m_data;
    const auto TARGET = data.currentFB;
    if (!TARGET || data.damage.empty())
        return;
    if (!g->shader) {
        static const std::string FRAGMENT =
#include "glass.frag.inc"
            ;
        g->shader = makeShared<CShader>();
        // The last argument: report a failure instead of aborting the session.
        if (!g->shader->createProgram(g_pHyprOpenGL->m_shaders->TEXVERTSRC, FRAGMENT.substr(1), true, true)) {
            g->broken = true;
            HyprlandAPI::addNotification(g->handle, "[glass-controls] the shader does not compile", CHyprColor{1, .2, .2, 1}, 8000);
            return;
        }
    }

    const double S = data.pMonitor->m_scale;
    quad.scale(S).round();
    CRegion damage = data.damage.copy().intersect(quad);
    if (damage.empty())
        return;

    // Copy what is behind, where an overview may have moved it.
    CBox from = quad;
    data.renderModif.applyToBox(from);
    from.round();
    const double X1 = std::max(0., from.x), Y1 = std::max(0., from.y), X2 = std::min(TARGET->m_size.x, from.x + from.w), Y2 = std::min(TARGET->m_size.y, from.y + from.h);
    if (X2 - X1 < 1 || Y2 - Y1 < 1)
        return;
    if (!g->copy)
        g->copy = g_pHyprRenderer->createFB(PASS);
    if (g->copy->m_size.x < from.w || g->copy->m_size.y < from.h || g->copy->m_drmFormat != TARGET->m_drmFormat)
        g->copy->alloc(std::max(g->copy->m_size.x, from.w), std::max(g->copy->m_size.y, from.h), TARGET->m_drmFormat);
    g_pHyprOpenGL->setCapStatus(GL_SCISSOR_TEST, false);
    g_pHyprOpenGL->bindFramebuffer(GL_READ_FRAMEBUFFER, fb(TARGET));
    g_pHyprOpenGL->bindFramebuffer(GL_DRAW_FRAMEBUFFER, fb(g->copy));
    glBlitFramebuffer(X1, Y1, X2, Y2, X1 - from.x, Y1 - from.y, X2 - from.x, Y2 - from.y, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    g_pHyprOpenGL->bindFramebuffer(GL_FRAMEBUFFER, fb(TARGET));
    g_pHyprOpenGL->setViewport(0, 0, TARGET->m_size.x, TARGET->m_size.y);

    auto shader = g_pHyprOpenGL->useShader(g->shader);
    auto matrix = g_pHyprRenderer->projectBoxToTarget(ctx, quad);
    matrix.transpose();
    shader->setUniformMatrix3fv(SHADER_PROJ, 1, GL_FALSE, matrix.getMatrix());
    shader->setUniformInt(SHADER_TEX, 0);
    const auto AT  = [&](const char* name) { return glGetUniformLocation(g->shader->program(), name); };
    const auto SET = [&](const char* name, auto... v) {
        const std::array<float, sizeof...(v)> V{float(v)...};
        if constexpr (sizeof...(v) == 1) glUniform1fv(AT(name), 1, V.data());
        if constexpr (sizeof...(v) == 2) glUniform2fv(AT(name), 1, V.data());
        if constexpr (sizeof...(v) == 3) glUniform3fv(AT(name), 1, V.data());
        if constexpr (sizeof...(v) == 4) glUniform4fv(AT(name), 1, V.data());
    };
    const auto LOCAL = [&](Vector2D p) { return (p + shift) * S - quad.pos(); };

    // As with Apple's, the optics grow with the height of the glass.
    const auto LENS = [&](double height) { SET("lens", .4 * height * S, .8 * height * S, .2 * height * S, .35 * height * S); };

    SET("quad", quad.w, quad.h);
    // Scaled down by an overview, the copy is smaller than the quad: no lens there.
    const bool SAME = from.size() == quad.size();
    SET("source", SAME ? 0 : (from.w - quad.w) / 2, SAME ? 0 : (from.h - quad.h) / 2);
    SET("valid", X1 - from.x + .5, Y1 - from.y + .5, X2 - from.x - .5, Y2 - from.y - .5);
    SET("scale", S);
    SET("alpha", a);
    SET("day", g->day.clamped());
    glUniform1i(AT("title"), title);
    glUniform1i(AT("text"), 1);

    const auto& s = m_springs;
    if (title) {
        const auto     BOX  = box();
        const Vector2D MID  = LOCAL({BOX.x + MARGIN + m_titleWidth / 2, middle(SMALL)}).round();
        const auto     SIZE = m_title->m_size;
        SET("pill", MID.x, MID.y, m_titleWidth / 2 * S, SMALL / 2 * S);
        LENS(SMALL);
        SET("shadow", .26, 3 * S, 5 * S);
        SET("light", 0, 0, 0);
        SET("flash", 0);
        SET("spot", 0, 0, 0, 0);
        SET("red", 0);
        SET("icons", 0, 1, 1, .9);
        SET("label", std::round(MID.x - SIZE.x / 2), std::round(MID.y - SIZE.y / 2), SIZE.x, SIZE.y);
        g_pHyprOpenGL->setActiveTexture(GL_TEXTURE1);
        m_title->bind();
    } else {
        const auto   PILL = pill();
        const auto   MID = LOCAL(PILL.middle), MOUSE = LOCAL(g->mouse - offset());
        const double T = s.size.clamped(), GROW = std::max(0., s.grow.value), PRESS = std::max(0., s.press.value);
        SET("pill", MID.x, MID.y, PILL.width / 2 * S, PILL.height / 2 * S);
        LENS(PILL.height);
        SET("shadow", lerp(.26, .44, T) + .1 * GROW, (lerp(3, 5, T) + 2 * GROW) * S, (lerp(5, 9, T) + 3 * GROW) * S);
        SET("light", MOUSE.x, MOUSE.y, GROW);
        SET("flash", .12 * PRESS);
        SET("spot", MID.x + s.spot.value * STEP * PILL.zoom * S, MID.y, 14.5 * PILL.zoom * S, lerp(.17, .83, s.red.clamped()) * s.lit.clamped());
        SET("red", s.red.clamped());
        SET("icons", MID.x, STEP * PILL.zoom * S, lerp(.76, 1, s.size.value) * PILL.zoom / lerp(SMALL / LARGE, 1, s.size.value) * S, lerp(.82, 1, T));
        SET("label", 0, 0, 1, 1);
    }
    g_pHyprOpenGL->setActiveTexture(GL_TEXTURE0);
    g->copy->getTexture()->bind();

    g_pHyprRenderer->blend(true);
    glBindVertexArray(shader->getUniformLocation(SHADER_SHADER_VAO));
    // Exactly the damage: the shadow would get darker where nothing was redrawn.
    damage.forEachRect([&](const auto& rect) {
        g_pHyprOpenGL->scissor(ctx, &rect, data.transformDamage);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    });
    g_pHyprOpenGL->scissor(ctx, nullptr);
    glBindVertexArray(0);
}

// Input ------------------------------------------------------------------------

static int rank(PHLWINDOW w) {
    return (w->onSpecialWorkspace() ? 4 : 0) + (w->m_state & Desktop::View::WINDOW_STATE_PINNED ? 2 : w->isFloating() ? 1 : 0);
}

// Whether nothing lies above the window there, popups included.
static bool reachable(PHLWINDOW w, const Vector2D& p) {
    if (!w->m_workspace || !w->m_workspace->visible() || !w->acceptsInput() || w->isBlockedByFullscreen() || w->hasPopupAt(p))
        return false;
    bool below = true;
    for (const auto& other : Desktop::windowState()->windows()) {
        if (other == w) {
            below = false;
            continue;
        }
        if (!validMapped(other) || other->isHidden() || !other->m_workspace || !other->m_workspace->visible())
            continue;
        if ((rank(other) > rank(w) || (rank(other) == rank(w) && !below)) && (other->getWindowMainSurfaceBox().containsPoint(p) || other->hasPopupAt(p)))
            return false;
    }
    return true;
}

static bool layerAt(const Vector2D& p) {
    const auto MONITOR = State::monitorState()->query().vec(p).run();
    if (!MONITOR)
        return true;
    Desktop::CViewHitTester tester{*Desktop::viewState()};
    for (const auto LAYER : {ZWLR_LAYER_SHELL_V1_LAYER_TOP, ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY}) {
        PHLLS    found;
        Vector2D at;
        tester.layerSurfaceAt(p, &MONITOR->m_layerSurfaceLayers[LAYER], &at, &found);
        if (found)
            return true;
    }
    return false;
}

// Aims every window's glass at the pointer and says what is under it.
static std::pair<SP<CControls>, eButton> look() {
    const auto                        P    = g->mouse;
    const bool                        BUSY = g->held > 0 || g_layoutManager->dragController()->target() || g_pSessionLockManager->isSessionLocked();
    std::pair<SP<CControls>, eButton> hit{nullptr, NONE};
    std::optional<bool>               layer;
    for (const auto& REF : g->all) {
        const auto C = REF.lock();
        if (!C || C->hidden())
            continue;
        const auto W      = C->window();
        const bool OTHER  = g->pressed && g->pressed.get() != C.get();
        auto       button = BUSY || OTHER ? NONE : C->buttonAt(P);
        if (button != NONE && ((g_pSeatManager->m_seatGrab && !g_pSeatManager->m_seatGrab->accepts(W->wlSurface()->resource())) || !reachable(W, P)))
            button = NONE;
        if (button != NONE && !layer)
            layer = layerAt(P);
        if (button != NONE && *layer)
            button = NONE;
        C->aim(button, g->pressed && !OTHER && g->pressedButton == button);
        if (C->m_moving)
            C->damageEntire();
        if (button != NONE && (!hit.first || rank(W) >= rank(hit.first->window())))
            hit = {C, button};
    }
    return hit;
}

static void setOver(bool over) {
    if (over == g->over)
        return;
    g->over = over;
    if (over) {
        g_pSeatManager->setPointerFocus(nullptr, {});
        Pointer::Cursor::overrideController->setOverride("left_ptr", Pointer::Cursor::CURSOR_OVERRIDE_DND);
    } else
        Pointer::Cursor::overrideController->unsetOverride(Pointer::Cursor::CURSOR_OVERRIDE_DND);
}

static void onMove(Event::SCallbackInfo& info) {
    g->mouse = g_pInputManager->getMouseCoordsInternal();
    if (g->mayDrag && g->mouse.distance(g->pressedAt) > 3) {
        g->mayDrag = false;
        if (g->pressed && validMapped(g->pressed->window())) {
            g->dragging = true;
            g->clicked.reset();
            setOver(false);
            g_layoutManager->beginDragTarget(g->pressed->window()->layoutTarget(), MBIND_MOVE);
        }
    }
    const auto HIT = look();
    AppMenu::hover(HIT.second == TITLE && !g->dragging ? HIT.first->window() : nullptr);
    if (g->dragging)
        return;
    const bool OVER = HIT.first || g->taken;
    setOver(OVER);
    if (OVER)
        info.cancelled = true;
}

static void raise(PHLWINDOW w) {
    if (Desktop::focusState()->window() != w)
        Desktop::focusState()->fullWindowFocus(w, Desktop::FOCUS_REASON_CLICK);
    if (w->isFloating())
        Desktop::windowState()->raise(w);
}

static void onButton(const IPointer::SButtonEvent& e, Event::SCallbackInfo& info) {
    using namespace Config::Actions;
    g->mouse = g_pInputManager->getMouseCoordsInternal();

    if (e.state == WL_POINTER_BUTTON_STATE_PRESSED) {
        const auto [CONTROLS, BUTTON] = look();
        // With a modifier it is Super and drag.
        if (!CONTROLS || g->taken || g_pInputManager->getModsFromAllKBs() & (Input::HL_MODIFIER_META | Input::HL_MODIFIER_CTRL | Input::HL_MODIFIER_ALT)) {
            g->held++;
            look();
            return;
        }
        info.cancelled = true;
        g->taken       = e.button;
        if (e.button != BTN_LEFT)
            return;
        const auto W     = CONTROLS->window();
        g->pressed       = CONTROLS;
        g->pressedButton = BUTTON;
        g->pressedAt     = g->mouse;
        if (BUTTON != CLOSE)
            raise(W);
        if (BUTTON == TITLE) {
            const auto NOW = Time::steadyNow();
            if (g->clicked.lock() == W && NOW - g->clickedAt < std::chrono::milliseconds(400)) {
                g->clicked.reset();
                (void)fullscreenWindow(Fullscreen::FSMODE_MAXIMIZED, false, W);
            } else {
                g->clicked   = W;
                g->clickedAt = NOW;
                g->mayDrag   = true;
            }
        }
        look();
        return;
    }

    if (!g->taken || *g->taken != e.button) {
        g->held = std::max(0, g->held - 1);
        look();
        return;
    }
    info.cancelled     = true;
    const auto CONTROLS = g->pressed.lock();
    const auto BUTTON   = g->pressedButton;
    if (g->dragging)
        g_layoutManager->endDragTarget();
    g->taken.reset();
    g->pressed.reset();
    g->pressedButton = NONE;
    g->mayDrag = g->dragging = false;
    const auto HIT = look();
    if (!CONTROLS || HIT.first != CONTROLS || HIT.second != BUTTON || !validMapped(CONTROLS->window()))
        return;
    const auto W = CONTROLS->window();
    switch (BUTTON) {
        case FLOAT: (void)floatWindow(TOGGLE_ACTION_TOGGLE, W); break;
        case FULL: (void)fullscreenWindow(Fullscreen::FSMODE_FULLSCREEN, false, W); break;
        case CLOSE: (void)closeWindow(W); break;
        default: break;
    }
}

// Frames -----------------------------------------------------------------------

// A floating window does not leave the screen at the top, however it got there:
// dragged, resized, or opened at 0, 0. Its glass has to fit as well.
static void keepOnScreen(const SP<CControls>& controls) {
    const auto W = controls->window();
    if (!validMapped(W) || !W->isFloating() || W->isHidden() || Fullscreen::controller()->isFullscreen(W) || W->backend().traits().overrideRedirect)
        return;
    const auto MONITOR = W->m_monitor.lock();
    const auto TARGET  = W->layoutTarget();
    if (!MONITOR || !TARGET)
        return;
    CBox         box = W->geometricBox(Desktop::View::IGeometric::GEOMETRIC_GOAL);
    const double TOP = MONITOR->m_position.y + (controls->hidden() ? 0 : SMALL / 2 + FREE);
    if (box.y >= TOP)
        return;
    const Vector2D ABOVE{box.x + box.w / 2, MONITOR->m_position.y - 1};
    if (std::ranges::any_of(State::monitorState()->monitors(), [&](const auto& m) { return m->logicalBox().containsPoint(ABOVE); }))
        return;
    const auto& DRAG     = g_layoutManager->dragController();
    const bool  DRAGGED  = DRAG->target() == TARGET;
    const bool  RESIZING = DRAGGED && DRAG->mode() != MBIND_MOVE;
    if (RESIZING)
        box.h -= TOP - box.y;
    box.y = TOP;
    TARGET->setPositionGlobal(box);
    if (DRAGGED)
        TARGET->warpPositionSize();
}

// Tells the shell where the windows are, so that the dock and the menu bar can
// make way. Hyprland itself sends nothing while one is dragged.
static void tellBox(const SP<CControls>& controls) {
    const auto W = controls->window();
    if (!validMapped(W))
        return;
    const CBox BOX = W->geometricBox(Desktop::View::IGeometric::GEOMETRIC_GOAL).round();
    if (BOX == controls->m_told)
        return;
    controls->m_told = BOX;
    IPC::Socket2::sock()->postEvent({.event = "glasswindow", .data = std::format("{:x},{},{},{},{}", (uintptr_t)W.get(), BOX.x, BOX.y, BOX.w, BOX.h)});
}

static void onFrame() {
    const auto   NOW = Time::steadyNow();
    const double DT  = std::min(.033, std::chrono::duration<double>(NOW - g->stepped).count());
    g->stepped       = NOW;
    bool moved       = false;
    g->day.step(DT);
    g->dawning = !g->day.settle();
    for (const auto& REF : std::vector{g->all}) {
        const auto C = REF.lock();
        if (!C)
            continue;
        keepOnScreen(C);
        tellBox(C);
        if ((C->step(DT) || g->dawning) && !C->hidden()) {
            C->damageEntire();
            moved = true;
        }
    }
    if (moved)
        look();
    Shadow::step(DT);
}

// What is damaged before a frame is drawn belongs to that frame: ask for the next.
static void afterFrame() {
    for (const auto& REF : g->all) {
        if (const auto C = REF.lock(); C && (C->m_moving || g->dawning))
            C->damageEntire();
    }
    Shadow::askForNext();
}

static void onAppearance(bool light) {
    static bool first = true;
    g->day.target = light;
    if (std::exchange(first, false))
        g->day.value = light;
    g->dawning = true;
    afterFrame();
}

static void add(PHLWINDOW w) {
    if (std::ranges::any_of(g->all, [&](const auto& c) { return c && c->window() == w; }))
        return;
    auto controls = makeShared<CControls>(w);
    g->all.emplace_back(controls);
    HyprlandAPI::addWindowDecoration(g->handle, w, controls);
    Shadow::add(g->handle, w);
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string{__hyprland_api_get_hash()} != __hyprland_api_get_client_hash())
        throw std::runtime_error("[glass-controls] built for another Hyprland");

    g          = makeUnique<SState>();
    g->handle  = handle;
    g->stepped = Time::steadyNow();
    g->mouse   = g_pInputManager->getMouseCoordsInternal();

    auto& events = Event::bus()->m_events;
    auto& on     = g->listeners;
    on.emplace_back(events.window.open.listen([](PHLWINDOW w) { add(w), AppMenu::opened(w); }));
    on.emplace_back(events.window.updateRules.listen([](PHLWINDOW w) {
        for (const auto& c : g->all)
            if (c && c->window() == w)
                c->update();
    }));
    on.emplace_back(events.window.title.listen([](PHLWINDOW w) {
        for (const auto& c : g->all)
            if (c && c->window() == w)
                c->damageEntire();
    }));
    on.emplace_back(events.input.mouse.move.listen([](Vector2D, Event::SCallbackInfo& info) { onMove(info); }));
    on.emplace_back(events.input.mouse.button.listen([](IPointer::SButtonEvent e, Event::SCallbackInfo& info) { onButton(e, info); }));
    on.emplace_back(events.render.pre.listen([](PHLMONITOR) { onFrame(); }));
    on.emplace_back(events.render.stage.listen([](const Event::SRenderStageEvent& e) {
        if (e.stage == RENDER_POST)
            afterFrame();
    }));

    for (const auto& w : Desktop::windowState()->windows())
        if (validMapped(w))
            add(w);
    for (const auto& m : State::monitorState()->monitors())
        g_pHyprRenderer->damageMonitor(m);
    Appearance::init(onAppearance);
    AppMenu::init(handle, on);

    return {"glass-controls", "Liquid Glass window controls", "lucsoft", "1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    Appearance::exit();
    AppMenu::exit();
    setOver(false);
    g_pHyprRenderer->context().m_pass.removeAllOfType(PASS);
    for (const auto& m : State::monitorState()->monitors())
        g_pHyprRenderer->damageMonitor(m);
    g_pHyprOpenGL->makeEGLCurrent();
    Shadow::exit();
    g.reset();
}
