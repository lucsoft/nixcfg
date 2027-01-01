-- The session's config. default.nix fills in the store paths.

hl.monitor({ output = "", mode = "highres", position = "auto", scale = 1 })

hl.on("hyprland.start", function()
    hl.exec_cmd("systemctl --user start glass-shell glass-wallpaper glass-idle glass-polkit glass-rfkill")
end)

hl.env("NIXOS_OZONE_WL", "1")
hl.env("XCURSOR_THEME", "Adwaita")
hl.env("XCURSOR_SIZE", "24")

local gaps_in, gaps_out, border = 5, 10, 1
hl.config({
    general = {
        gaps_in = gaps_in, gaps_out = gaps_out, border_size = border, layout = "dwindle", resize_on_border = true,
        col = { active_border = "rgba(ffffff8c)", inactive_border = "rgba(00000000)" },
    },
    decoration = {
        rounding = 14,
        rounding_power = 2.4,
        shadow = { enabled = true, range = 24, render_power = 3, color = "rgba(00000066)" },
        blur = { enabled = true, size = 8, passes = 3 },
    },
    -- A dragged window goes to whichever side of another the pointer is on.
    dwindle = { preserve_split = true, precise_mouse_move = true },
    input = { kb_layout = "de", kb_variant = "nodeadkeys", numlock_by_default = true, follow_mouse = 2 },
    misc = {
        disable_hyprland_logo = true,
        disable_splash_rendering = true,
        force_default_wallpaper = 0,
        focus_on_activate = true,
        vrr = 2,   -- fullscreen only
    },
    ecosystem = { no_update_news = true, no_donation_nag = true },
})

hl.curve("out", { type = "bezier", points = { { 0.22, 1 }, { 0.36, 1 } } })
hl.curve("spring", { type = "spring", mass = 1, stiffness = 260, damping = 28 })
hl.animation({ leaf = "windows", enabled = true, speed = 4, spring = "spring", style = "popin 92%" })
hl.animation({ leaf = "fade", enabled = true, speed = 2.5, bezier = "out" })
hl.animation({ leaf = "layers", enabled = true, speed = 2.5, bezier = "out", style = "fade" })
-- The shell animates opening itself; a fade on top would show windows twice.
hl.animation({ leaf = "layersIn", enabled = false })
hl.animation({ leaf = "fadeLayersIn", enabled = false })
hl.animation({ leaf = "workspaces", enabled = true, speed = 4, spring = "spring", style = "slide" })

-- Glass ----------------------------------------------------------------------

hl.plugin.load("@hyprglass@/lib/libhyprglass.so")

if hl.plugin.hyprglass then
    local hg = hl.plugin.hyprglass
    hg.config({
        default_theme = "dark",
        layers = { enabled = true, mask_mode = "contour", mask_threshold = 0.08, mask_feather = 0.12 },
    })
    -- Liquid Greeter's glass: a sharp lens at the rim, a soft face.
    hg.preset("greeter", {
        inherits = "clear",
        blur_strength = 0.35,
        glass_opacity = 1.0,
        tint_color = 0x2121211a,
        brightness = 0.96, contrast = 1.0, saturation = 1.15, adaptive_dim = 0.22,
        refraction_strength = 1.0,
        edge_thickness_px = 18,
        edge_height = 34,
        fresnel_strength = 0.35,
        fresnel_reflection = 0.45,
        specular_strength = 0.35,
        bevel_strength = 0, -- shell/Glass.qml draws the edge light
        bevel_angle = 325,
        chromatic_aberration = 0.12,
    })
    -- Result lists and notifications carry text, so more blur.
    hg.preset("sheet", { inherits = "greeter", blur_strength = 0.9, tint_color = 0x1c1c1c30, adaptive_dim = 0.35 })
    -- The digits are thin strokes: all rim.
    hg.preset("digits", {
        inherits = "greeter", blur_strength = 0.1, tint_color = 0xffffff0a, brightness = 1.15,
        refraction_strength = 1.0, edge_thickness_px = 10, edge_height = 34,
        fresnel_strength = 0.6, bevel_strength = 1.0, bevel_size = 2.2,
    })
    hg.preset("backdrop", {
        inherits = "clear", xray = true, blur_strength = 0, brightness = 0.9, contrast = 1.08, saturation = 1.2,
        refraction_strength = 0, fresnel_strength = 0, specular_strength = 0, chromatic_aberration = 0,
    })
    hg.layer("glass-clock", { preset = "digits", mask_threshold = 0.03, mask_feather = 0 })
    hg.layer("glass-bar", { preset = "greeter" })
    hg.layer("glass-overlay", { preset = "sheet" })
    hg.layer("glass-panel", { preset = "sheet" })
    hg.layer("glass-toasts", { preset = "sheet" })
    hg.layer("glass-landing", { preset = "greeter" })
    hg.layer("glass-volume", { preset = "greeter" })
    hg.layer("glass-backdrop", { preset = "backdrop", mask_mode = "alpha" })
end

hl.layer_rule({ match = { namespace = "glass-backdrop" }, order = 1 })
hl.layer_rule({ match = { namespace = "glass-landing" }, no_anim = true })
-- Last is on top: above the overlay, which would take the pointer.
hl.layer_rule({ match = { namespace = "glass-panel" }, order = -1, no_anim = true })
hl.layer_rule({ match = { namespace = "glass-bar" }, order = -2, no_anim = true })
hl.layer_rule({ match = { namespace = "glass-corner" }, order = -3, no_anim = true })

-- Title bars -----------------------------------------------------------------

-- libadwaita's header bar, for floating windows that do not draw their own.
hl.plugin.load("@hyprbars@/lib/libhyprbars.so")

local title_bar = 37
if hl.plugin.hyprbars then
    hl.config({ plugin = { hyprbars = {
        bar_height = title_bar, bar_color = "rgb(2e2e32)", bar_padding = 7, bar_button_padding = 6,
        bar_precedence_over_border = true,
        bar_text_font = "Adwaita Sans", bar_text_size = 15, bar_text_weight = "bold", ["col.text"] = "rgb(ffffff)",
        on_double_click = [[hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })']],
    } } })
    hl.plugin.hyprbars.add_button({
        bg_color = "rgba(ffffff1a)", fg_color = "rgb(ffffff)", size = 22, icon = "close",
        action = "hyprctl dispatch 'hl.dsp.window.close()'",
    })
    hl.window_rule({ match = { float = false }, ["hyprbars:no_bar"] = true })
    hl.window_rule({ match = { focus = false }, ["hyprbars:bar_color"] = "rgb(222226)", ["hyprbars:title_color"] = "rgba(ffffff80)" })
end

-- Hyprland places a window before it has a title bar.
local function keep_title_bar_on_screen(window)
    local monitor, reserved, at, size = window.monitor, window.monitor.reserved, window.at, window.size
    local left, top = monitor.x + reserved.left + gaps_out, monitor.y + reserved.top + gaps_out + title_bar
    if at.y >= top then return end
    local right = monitor.x + monitor.width / monitor.scale - reserved.right - gaps_out
    local bottom = monitor.y + monitor.height / monitor.scale - reserved.bottom - gaps_out
    local width, height = math.min(size.x, right - left), math.min(size.y, bottom - top)
    local target = "address:" .. window.address
    hl.dispatch(hl.dsp.window.resize({ window = target, x = width, y = height }))
    hl.dispatch(hl.dsp.window.move({ window = target, x = math.max(left, math.min(at.x, right - width)), y = top }))
end
-- Where every window floats, a new one does too. The rule has to be in place
-- before it opens, or it would be tiled for a moment.
local float_new = hl.window_rule({ match = { class = ".*" }, float = true, enabled = false })
local function update_float_new(closing)
    local workspace = hl.get_active_special_workspace() or hl.get_active_workspace()
    local floating, tiled = false, false
    for _, window in ipairs(workspace and workspace:get_windows() or {}) do
        if window.mapped and not window.hidden and not window.pinned and window.address ~= closing then
            if window.floating then floating = true else tiled = true end
        end
    end
    float_new:set_enabled(floating and not tiled)
end
for _, event in ipairs({
    "window.open", "window.destroy", "window.update_state", "window.move_to_workspace",
    "workspace.active", "workspace.special_active", "monitor.focused", "config.reloaded",
}) do
    hl.on(event, function() update_float_new() end)
end
hl.on("window.close", function(window) update_float_new(window.address) end)

-- All of them open in the middle: do not cover one of the same size.
local function step_aside(window)
    local at, size, moved = window.at, window.size, true
    local bottom = window.monitor.y + window.monitor.height / window.monitor.scale - gaps_out
    while moved and at.y + size.y + 40 <= bottom do
        moved = false
        for _, other in ipairs(window.workspace:get_windows()) do
            if other.address ~= window.address and other.floating and math.abs(other.at.x - at.x) < 8 and math.abs(other.at.y - at.y) < 8
                and math.abs(other.size.x - size.x) < 8 and math.abs(other.size.y - size.y) < 8 then
                at, moved = { x = at.x + 40, y = at.y + 40 }, true
            end
        end
    end
    if at.x ~= window.at.x then hl.dispatch(hl.dsp.window.move({ window = "address:" .. window.address, x = at.x, y = at.y })) end
end

hl.on("window.open", function(window)
    -- Not menus and games.
    if not window.floating or window.xwayland or window.fullscreen ~= 0 then return end
    keep_title_bar_on_screen(window)
    step_aside(window)
end)
local function toggle_floating()
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
    local window = hl.get_active_window()
    if window and window.floating then keep_title_bar_on_screen(window) end
end

-- Dragging -------------------------------------------------------------------

-- Tells the shell where a dragged tiled window would land, for
-- shell/Landing.qml. The same sums as Hyprland's dwindle layout: the tile
-- nearest to the pointer, halved on the side the pointer is on.
local function landing(window, pointer)
    local monitor, reserved = window.monitor, window.monitor.reserved
    local area = {
        left = monitor.x + reserved.left + gaps_out, right = monitor.x + monitor.width / monitor.scale - reserved.right - gaps_out,
        top = monitor.y + reserved.top + gaps_out, bottom = monitor.y + monitor.height / monitor.scale - reserved.bottom - gaps_out,
    }
    -- A tile includes the gap to its neighbours, but not the one to the screen.
    local function pad(box, by)
        if math.abs(box.left - area.left) > 2 then box.left = box.left - by end
        if math.abs(box.right - area.right) > 2 then box.right = box.right + by end
        if math.abs(box.top - area.top) > 2 then box.top = box.top - by end
        if math.abs(box.bottom - area.bottom) > 2 then box.bottom = box.bottom + by end
        return box
    end
    local tile, least
    for _, other in ipairs(window.workspace:get_windows()) do
        if other.address ~= window.address and other.mapped and not other.floating and not other.hidden then
            local at, size = other.at, other.size
            local box = pad({
                left = at.x - border, right = at.x + size.x + border,
                top = at.y - border, bottom = at.y + size.y + border,
            }, gaps_in)
            local x = math.max(box.left - pointer.x, 0, pointer.x - box.right)
            local y = math.max(box.top - pointer.y, 0, pointer.y - box.bottom)
            if not least or x * x + y * y < least then tile, least = box, x * x + y * y end
        end
    end
    if not tile then return area end
    local middle = { x = (tile.left + tile.right) / 2, y = (tile.top + tile.bottom) / 2 }
    local x, y = pointer.x - middle.x, pointer.y - middle.y
    if math.abs(y) * (tile.right - tile.left) < math.abs(x) * (tile.bottom - tile.top) then
        tile[x > 0 and "left" or "right"] = middle.x
    else
        tile[y > 0 and "top" or "bottom"] = middle.y
    end
    return pad(tile, -gaps_in)
end

local dragged, before, told
local function tell(text)
    if text ~= told then hl.dispatch(hl.dsp.event("landing " .. text)) end
    told = text
end
local follow
local function stop()
    dragged, before = nil, nil
    follow:set_enabled(false)
    tell("")
end
follow = hl.timer(function()
    local window = dragged and hl.get_window("address:" .. dragged)
    if not window or not window.floating then return stop() end
    local pointer, at, size = hl.get_cursor_pos(), window.at, window.size
    local now = { x = pointer.x - at.x, y = pointer.y - at.y, px = pointer.x, py = pointer.y, at = at }
    if before and now.px == before.px and now.py == before.py then return end
    local first = not before
    before = before or now
    if first then return end
    -- Floated by key, or dropped and still floating: it stays behind.
    if math.abs(now.x - before.x) > 2 or math.abs(now.y - before.y) > 2 then return stop() end
    before.px, before.py = now.px, now.py
    -- Far enough to tell the two apart.
    before.far = before.far or math.abs(at.x - before.at.x) > 6 or math.abs(at.y - before.at.y) > 6
    if not before.far then return end
    local monitor, box = window.monitor, landing(window, pointer)
    tell(string.format("%s %.0f %.0f %.0f %.0f %.0f %.0f %.0f %.0f", monitor.name,
        box.left - monitor.x, box.top - monitor.y, box.right - box.left, box.bottom - box.top,
        at.x - monitor.x - border, at.y - monitor.y - border, size.x + 2 * border, size.y + 2 * border))
end, { timeout = 7, type = "repeat" })
follow:set_enabled(false)
-- Hyprland floats a tiled window for as long as it is dragged.
hl.on("window.update_state", function(window, changes)
    if changes.float then
        dragged, before = window.address, nil
        follow:set_enabled(true)
    elseif changes.float == false and window.address == dragged then
        stop()
    end
end)

-- Games ----------------------------------------------------------------------

-- Straight to fullscreen: no gaps, no bar, no compositing. Not every .exe:
-- those are launchers and installers too, and Wine games ask for it themselves.
for _, match in ipairs({
    { content = "game" },
    { class = "^(gamescope|steam_app_.*)$" },
}) do
    hl.window_rule({ match = match, fullscreen = true, idle_inhibit = "fullscreen" })
end

-- The wallpaper stops drawing behind a fullscreen window.
local function update_wallpaper()
    local covered = true
    for _, monitor in ipairs(hl.get_monitors()) do
        local workspace = monitor.active_workspace
        covered = covered and workspace ~= nil and workspace.has_fullscreen
    end
    hl.exec_cmd("@wallpaper@ " .. (covered and "pause" or "resume"))
end
for _, event in ipairs({ "window.fullscreen", "window.close", "workspace.active" }) do
    hl.on(event, update_wallpaper)
end

hl.window_rule({ match = { class = ".*" }, suppress_event = "maximize" })
hl.window_rule({ match = { class = "^(xdg-desktop-portal-gtk|org.gnome.Calculator|org.gnome.NautilusPreviewer|.*[Pp]olkit.*)$" }, float = true, center = true })

-- Keys -----------------------------------------------------------------------

local function key(combo, dispatcher, opts) hl.bind(combo, dispatcher, opts) end

-- On release, so that a combination with Super does not open the overview too.
key("Super_L", hl.dsp.global("glass:overview"), { release = true })
key("Super_L", hl.dsp.global("glass:prepare"), { non_consuming = true })
key("SUPER + space", hl.dsp.global("glass:spotlight"))
key("SUPER + A", hl.dsp.global("glass:launchpad"))
key("SUPER + N", hl.dsp.global("glass:control"))

key("SUPER + Return", hl.dsp.exec_cmd("kgx"))
key("SUPER + E", hl.dsp.exec_cmd("nautilus --new-window"))
key("SUPER + L", hl.dsp.exec_cmd("loginctl lock-session"))
key("SUPER + Q", hl.dsp.window.close())
key("ALT + F4", hl.dsp.window.close())
key("SUPER + F", hl.dsp.window.fullscreen())
key("SUPER + V", toggle_floating)
key("SUPER + J", hl.dsp.layout("togglesplit"))
key("ALT + Tab", hl.dsp.window.cycle_next())
key("Print", hl.dsp.exec_cmd("grimblast --freeze copysave area"))
key("SUPER + SHIFT + D", hl.dsp.exec_cmd("grimblast --freeze copysave area"))
key("SHIFT + Print", hl.dsp.exec_cmd("grimblast copysave output"))

for _, direction in ipairs({ "left", "right", "up", "down" }) do
    key("SUPER + " .. direction, hl.dsp.focus({ direction = direction }))
    key("SUPER + SHIFT + " .. direction, hl.dsp.window.move({ direction = direction }))
end
for i = 1, 9 do
    key("SUPER + " .. i, hl.dsp.focus({ workspace = i }))
    key("SUPER + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end
-- The scratchpad, over whatever is open. Empty, it starts with a terminal.
hl.workspace_rule({ workspace = "special:scratchpad", on_created_empty = "kgx" })
key("SUPER + S", hl.dsp.workspace.toggle_special("scratchpad"))
key("SUPER + SHIFT + S", hl.dsp.window.move({ workspace = "special:scratchpad" }))
key("SUPER + Page_Down", hl.dsp.focus({ workspace = "e+1" }))
key("SUPER + Page_Up", hl.dsp.focus({ workspace = "e-1" }))
key("SUPER + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
key("SUPER + mouse_up", hl.dsp.focus({ workspace = "e-1" }))
key("SUPER + mouse:272", hl.dsp.window.drag(), { mouse = true })
key("SUPER + mouse:273", hl.dsp.window.resize(), { mouse = true })

local media = { locked = true, repeating = true }
for _, name in ipairs({ "RaiseVolume", "LowerVolume", "Mute" }) do
    key("XF86Audio" .. name, hl.dsp.global("glass:volume"), { locked = true })
end
key("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+"), media)
key("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), media)
key("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
key("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
key("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), { locked = true })
key("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
