#include "shadow.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

#include <GLES3/gl32.h>
#include <hyprland/src/desktop/rule/windowRule/WindowRuleApplicator.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowPresentation.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/render/OpenGL.hpp>
#include <hyprland/src/render/Renderer.hpp>
#include <hyprland/src/render/WindowRenderPresentation.hpp>
#include <hyprland/src/render/decorations/IHyprWindowDecoration.hpp>
#include <hyprland/src/render/pass/PassElement.hpp>

using namespace Render::GL;
using std::lerp;

constexpr auto   PASS  = "GlassShadow";
constexpr double REACH = 92, DROP = 22; // logical pixels; 2.7 sigma

class CShadow;
struct SShadows {
    std::vector<WP<CShadow>> all;
    SP<CShader>  shader;
    bool                     broken = false;
};
static UP<SShadows> g;

class CShadow : public IHyprWindowDecoration {
  public:
    CShadow(PHLWINDOW w) : IHyprWindowDecoration(w), m_window(w), m_floating(w->isFloating()), m_active(0) {}
    ~CShadow() override {
        if (g)
            std::erase_if(g->all, [this](const auto& o) { return !o || o.get() == this; });
    }

    // Not room that is taken, but what has to be redrawn when the window moves.
    SDecorationPositioningInfo getPositioningInfo() override {
        SDecorationPositioningInfo info;
        info.policy         = DECORATION_POSITION_ABSOLUTE;
        info.desiredExtents = {{REACH, REACH - DROP}, {REACH, REACH + DROP}};
        return info;
    }
    void             onPositioningReply(const SDecorationPositioningReply&) override {}
    eDecorationType  getDecorationType() override { return DECORATION_CUSTOM; }
    eDecorationLayer getDecorationLayer() override { return DECORATION_LAYER_BOTTOM; }
    uint64_t         getDecorationFlags() override { return DECORATION_NON_SOLID; }
    std::string      getDisplayName() override { return PASS; }
    void             updateWindow(PHLWINDOW) override {}
    void             draw(Render::CRenderContext& ctx, PHLMONITOR monitor, const float& a, const Render::SWindowRenderPresentation& presentation) override;

    CBox             bounds() const { return m_window->getWindowMainSurfaceBox().translate(Vector2D{0., DROP}).expand(REACH); }

    void             damageEntire() override {
        const auto W = m_window.lock();
        if (!validMapped(W) || m_floating <= 0)
            return;
        const bool PINNED = bool(W->m_state & Desktop::View::WINDOW_STATE_PINNED);
        CRegion    region{bounds()};
        region.subtract(W->getWindowMainSurfaceBox().expand(-W->presentation().rounding()).noNegativeSize());
        region.translate((W->m_workspace && !PINNED ? W->m_workspace->m_renderOffset->value() : Vector2D{}) + W->presentation().floatingOffset());
        g_pHyprRenderer->damageRegion(region);
    }

    void step(double seconds) {
        const auto W = m_window.lock();
        if (!validMapped(W))
            return;
        const double FLOATING = W->isFloating(), ACTIVE = Desktop::focusState()->window() == W;
        m_moving              = FLOATING != m_floating || ACTIVE != m_active;
        if (!m_moving)
            return;
        const auto TOWARDS = [&](double& value, double target) {
            value += (target - value) * (1 - std::exp(-seconds / .06));
            if (std::abs(target - value) < .004)
                value = target;
        };
        damageEntire();
        TOWARDS(m_floating, FLOATING);
        TOWARDS(m_active, ACTIVE);
        damageEntire();
    }

    void         render(Render::CRenderContext& ctx, CBox quad, CBox window, float a);

    PHLWINDOWREF m_window;
    double       m_floating, m_active;
    bool         m_moving = false;
};

class CShadowElement : public IPassElement {
  public:
    CShadowElement(WP<CShadow> shadow, CBox box, CBox window, float a) : m_shadow(shadow), m_box(box), m_windowBox(window), m_alpha(a) {}

    std::vector<UP<IPassElement>> draw(Render::CRenderContext& ctx) override {
        if (m_shadow && m_shadow->m_window)
            m_shadow->render(ctx, m_box, m_windowBox, m_alpha);
        return {};
    }
    bool                needsLiveBlur(Render::CRenderContext&) override { return false; }
    bool                needsPrecomputeBlur(Render::CRenderContext&) override { return false; }
    const char*         passName() override { return PASS; }
    ePassElementType    type() override { return EK_CUSTOM; }
    std::optional<CBox> boundingBox(Render::CRenderContext&) override { return m_box; }

  private:
    WP<CShadow> m_shadow;
    CBox        m_box, m_windowBox;
    float       m_alpha;
};

void CShadow::draw(Render::CRenderContext& ctx, PHLMONITOR monitor, const float& a, const Render::SWindowRenderPresentation& presentation) {
    const auto W = m_window.lock();
    if (!g || g->broken || m_floating <= 0 || !validMapped(W) || !W->m_ruleApplicator->decorate().valueOrDefault() || W->m_ruleApplicator->noShadow().valueOrDefault() ||
        Fullscreen::controller()->isFullscreen(W))
        return;
    const auto SHIFT = presentation.workspaceOffset + presentation.floatingOffset - monitor->m_position;
    g_pHyprRenderer->addPassElement(
        ctx, makeUnique<CShadowElement>(dynamicPointerCast<CShadow>(self()), bounds().translate(SHIFT).round(), W->getWindowMainSurfaceBox().translate(SHIFT), a));
}

void CShadow::render(Render::CRenderContext& ctx, CBox quad, CBox window, float a) {
    if (!g->shader) {
        static const std::string FRAGMENT =
#include "shadow.frag.inc"
            ;
        g->shader = makeShared<CShader>();
        if (!g->shader->createProgram(g_pHyprOpenGL->m_shaders->TEXVERTSRC, FRAGMENT.substr(1), true, true)) {
            g->broken = true;
            return;
        }
    }

    auto&        data = ctx.m_data;
    const double S    = data.pMonitor->m_scale;
    quad.scale(S).round();
    window.scale(S).round();
    const double RADIUS = m_window->presentation().rounding() * S;
    CRegion      damage = data.damage.copy().intersect(quad);
    damage.subtract(window.copy().expand(-std::ceil(RADIUS)).noNegativeSize());
    if (damage.empty())
        return;

    auto shader = g_pHyprOpenGL->useShader(g->shader);
    auto matrix = g_pHyprRenderer->projectBoxToTarget(ctx, quad);
    matrix.transpose();
    shader->setUniformMatrix3fv(SHADER_PROJ, 1, GL_FALSE, matrix.getMatrix());
    const auto   AT     = [&](const char* name) { return glGetUniformLocation(g->shader->program(), name); };
    const auto   MIDDLE = window.middle() - quad.pos();
    const double T      = m_active;
    glUniform2f(AT("quad"), quad.w, quad.h);
    glUniform2f(AT("middle"), MIDDLE.x, MIDDLE.y);
    glUniform2f(AT("size"), window.w / 2, window.h / 2);
    glUniform2f(AT("corner"), RADIUS, m_window->presentation().roundingPower());
    glUniform3f(AT("far"), lerp(.36, .55, T), lerp(10, DROP, T) * S, lerp(22, 34, T) * S);
    glUniform3f(AT("near"), lerp(.20, .26, T), 1 * S, 2.5 * S);
    glUniform1f(AT("alpha"), a * m_floating);

    g_pHyprRenderer->blend(true);
    glBindVertexArray(shader->getUniformLocation(SHADER_SHADER_VAO));
    damage.forEachRect([&](const auto& rect) {
        g_pHyprOpenGL->scissor(ctx, &rect, data.transformDamage);
        glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    });
    g_pHyprOpenGL->scissor(ctx, nullptr);
    glBindVertexArray(0);
}

void Shadow::add(HANDLE handle, PHLWINDOW window) {
    if (!g)
        g = makeUnique<SShadows>();
    auto shadow = makeShared<CShadow>(window);
    g->all.emplace_back(shadow);
    HyprlandAPI::addWindowDecoration(handle, window, shadow);
}

void Shadow::step(double seconds) {
    for (const auto& s : g ? g->all : std::vector<WP<CShadow>>{})
        if (s)
            s->step(seconds);
}

void Shadow::askForNext() {
    for (const auto& s : g ? g->all : std::vector<WP<CShadow>>{})
        if (s && s->m_moving)
            s->damageEntire();
}

void Shadow::exit() {
    g_pHyprRenderer->context().m_pass.removeAllOfType(PASS);
    g.reset();
}
