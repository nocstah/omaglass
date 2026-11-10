-- Omaglass — the engine. Hyprland Lua, loaded by the shell plugin's loader
-- (~/.config/hypr/omaglass.lua) on every config reload, and injected with
-- `hyprctl eval` for immediate effect. Re-entrant: unloads its previous
-- registration first. Everything plugin-side is guarded — the rules are
-- plain Hyprland and apply whether or not hyprglass is loaded.
--
-- Options arrive in _G.GLASS_OPTS (see Service.qml / manifest.json).
--
-- What it does, on every theme:
--   * terminals are glass panes (hyprglass_enabled) that sample the
--     wallpaper only (hyprglass x-ray: every preset gets an "<name>_xray"
--     twin and the window default is the x-ray one) and are held
--     compositor-opaque so the glass shows through the terminal's OWN alpha
--   * chilled windows (Omachill's chillmode tag) are glass too
--   * fullscreen windows never are
--   * shadows: contact (an unfocused window over another window casts a
--     shadow only there, a lone one none, the focused window keeps the
--     theme's), theme (Hyprland's as the theme sets them), or flat (none)
--   * the material, unless the theme owns it (_G.glass_theme_owned): light
--     or dark from the theme's mode, neutral colour handling, the frost as
--     the default preset, "sheer" and "crystal" for the looks, glass on the
--     shell's layers
--   * per-window looks on two keys, and omaglass.* for the bar widget:
--       readability   glass -> milky -> solid -> glass
--       looks         glass -> clear -> sheer -> native -> contrast -> block
--     State is one static window tag, glass_<look>; none = the default.
--     Every toggle emits `custom>>omaglass <address> <look>` on the event
--     socket so the bar can follow without polling.

local OPTS = type(_G.GLASS_OPTS) == "table" and _G.GLASS_OPTS or {}
local function opt(key, default)
  local v = OPTS[key]
  if v == nil then return default end
  return v
end

-- pad-.*: scratch pads (a terminal under its own app-id so a rule can park it
-- in a special workspace) are terminals too.
local TERMINALS  = opt("terminal_classes", "^(foot|com\\.mitchellh\\.ghostty|Alacritty|kitty|pad-.*)$")
local HELPER     = tostring(opt("helper", "")) -- bin/glass-foot, absolute path
local NOTIFY     = opt("notify", true) ~= false
local MILKY      = tonumber(opt("milky_alpha", 65)) or 65
local CLEAR      = tonumber(opt("clear_alpha", 45)) or 45
local FROST      = tonumber(opt("frost", 30)) or 30
local KEY_READ   = opt("key_readability", "SUPER + CTRL + G")
local KEY_LOOKS  = opt("key_looks", "SUPER + CTRL + ALT + G")

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- The default look, per theme: what "All windows" chose while this theme was
-- active. Kept under ~/.local/state/omaglass/looks/<theme>, mirrored to
-- default-look (the bar reads that), and re-applied to every glass window
-- when the theme changes — each theme gets its own choice back.
local STATE_DIR    = os.getenv("HOME") .. "/.local/state/omaglass"
local LOOKS_DIR    = STATE_DIR .. "/looks"
local DEFAULT_FILE = STATE_DIR .. "/default-look"
local APPLIED_FILE = STATE_DIR .. "/applied-theme"
local function read_line(path)
  local f = io.open(path)
  if not f then return nil end
  local v = (f:read("*l") or ""):gsub("%s+", "")
  f:close()
  return v ~= "" and v or nil
end
local function write_line(path, value)
  local f = io.open(path, "w")
  if f then f:write(value, "\n") f:close() end
end
local function theme_name()
  local n = read_line(os.getenv("HOME") .. "/.local/state/omarchy/current/theme.name")
  return (n or "default"):gsub("[^%w%-%._]", "_")
end
local function read_default()
  return read_line(LOOKS_DIR .. "/" .. theme_name()) or "glass"
end
local function write_default(name)
  os.execute("mkdir -p " .. q(LOOKS_DIR))
  write_line(LOOKS_DIR .. "/" .. theme_name(), name)
  write_line(DEFAULT_FILE, name)
end
-- First run after the per-theme change: carry the old single default over to
-- the theme active at that moment — once; other themes start at "glass".
if not read_line(LOOKS_DIR .. "/.seeded") then
  os.execute("mkdir -p " .. q(LOOKS_DIR))
  if read_line(DEFAULT_FILE) then write_default(read_line(DEFAULT_FILE)) end
  write_line(LOOKS_DIR .. "/.seeded", "1")
end

-- Re-entrant: tear down the previous registration first.
if type(_G.omaglass) == "table" and type(_G.omaglass.unload) == "function" then
  pcall(_G.omaglass.unload)
end
local live = { rules = {}, keys = {}, subs = {} }
local function rule(spec) live.rules[#live.rules + 1] = hl.window_rule(spec) end

-- ---- rules: plain Hyprland ---------------------------------------------------
local background = opt("background", true)
if opt("terminals", true) then
  -- Compositor-opaque with "override" (a plain "1 1" loses the race against
  -- Omarchy's default-opacity rule at map); the glass shows through the
  -- terminal's own alpha. Class match: reliable at map time, tag-chained
  -- rules are not.
  rule({ match = { class = TERMINALS }, tag = "-default-opacity", opacity = "1 override 1 override" })
  rule({ match = { class = TERMINALS }, tag = "+hyprglass_enabled" })
end
if opt("chilled", true) then
  rule({ match = { tag = "chillmode" }, tag = "+hyprglass_enabled" })
end
-- X-ray needs no rule: it is a preset setting since hyprglass v0.10.0, and
-- with `background` on the window default preset is an x-ray twin (see the
-- per-window looks below), so a glass window gets it the moment it is glass.
-- No "+": Hyprland records a rule's tag effect verbatim and, when the rule
-- stops matching, removes "<effect>*" — so "+hyprglass_disabled" looks for
-- "+hyprglass_disabled*", never finds it, and the tag outlives fullscreen,
-- leaving the window without glass. A bare tag is removed as it should be.
-- Reported upstream: https://github.com/hyprwm/Hyprland/discussions/16423
-- Only here: a bare tag toggles, and the rules above can both match one
-- window, so theirs keep the "+" (their matches rarely change anyway).
rule({ match = { fullscreen = true }, tag = "hyprglass_disabled" })

-- Shadows: "contact" (default) — the focused window keeps the theme's
-- shadow, an unfocused one casts the contact shadow only where it lies over
-- another window; "theme" — Hyprland's shadows as the theme sets them, no
-- contact shadow; "flat" — none at all.
local SHADOWS        = tostring(opt("shadows", "contact"))
local SHADOW_RANGE   = math.max(1, tonumber(opt("shadow_range", 28)) or 28)
local SHADOW_PERCENT = math.max(0, math.min(100, tonumber(opt("shadow_strength", 28)) or 28))
if SHADOWS == "contact" then
  -- One shadow system on every theme: the focused window gets a GLOW — wide
  -- (2.5x the contact range), soft falloff, moderate strength (1.5x the
  -- contact shadow's, capped) — inactive windows none (the contact shadow
  -- says when one covers another). Themes and look engines that set their
  -- own are overridden here; pick "theme" to keep theirs.
  hl.config({ decoration = { shadow = {
    enabled = true,
    range = math.floor(SHADOW_RANGE * 2.5 + 0.5),
    render_power = 2,
    offset = "0 6",
    scale = 0.98,
    color = string.format("rgba(000000%02x)", math.floor(math.min(85, SHADOW_PERCENT * 1.5) * 255 / 100 + 0.5)),
    color_inactive = "rgba(00000000)",
  } } })
elseif SHADOWS == "flat" then
  hl.config({ decoration = { shadow = { enabled = false } } })
end

-- ---- the material (hyprglass) ----------------------------------------------
local function theme_mode() -- "light" | "dark" from the current theme's colors.toml
  local f = io.open(os.getenv("HOME") .. "/.local/state/omarchy/current/theme/colors.toml")
  if not f then return "dark" end
  local mode = "dark"
  for line in f:lines() do
    local m = line:match('^mode%s*=%s*"(%a+)"')
    if m then mode = m break end
  end
  f:close()
  return mode
end

-- ---- Hyprland's own blur ------------------------------------------------------
-- Everything that is not a glass pane still goes through Hyprland's blur:
-- popups, the special workspaces (pads, scratchpad) and the translucent
-- windows that are not glass (Omarchy's default-opacity rule leaves most
-- windows a few percent see-through). Tuned to sit with the frost. `special` stays
-- off: it frosts and smears the whole desktop behind a pad (2026-10-27). ignore_opacity = false weights the blur by the window's own
-- alpha, so a 96 % window shows a hint of what is beneath rather than a full
-- frost. Two passes with xray instead of three: near-identical, measurably
-- less GPU on dual 4K. A theme that ships its own blur (glass_theme_owned)
-- keeps it.
if opt("native_blur", true) and not _G.glass_theme_owned then
  hl.config({ decoration = { blur = {
    -- size 16 / passes 2, not 8: Hyprland's live-blur damage margin is
    -- 1.5 * size * 2^passes, and that margin is the only thing keeping the
    -- texels the glass shader reads inside finalDamage. The "clear" preset
    -- (frost 30, 5 iterations) reads up to 80px past a window's edge; size 8
    -- gave 48px, so edges went stale under motion. 16 gives 96px.
    enabled = true, special = false, size = 16, passes = 2, xray = true, new_optimizations = true,
    ignore_opacity = false, vibrancy = 0.24, vibrancy_darkness = 0.15, noise = 0.015,
    contrast = 1.05, brightness = 1.0, popups = true, popups_ignorealpha = 0.4,
  } } })
end

local HAVE_PLUGIN = hl.plugin and hl.plugin.hyprglass and true or false
if HAVE_PLUGIN then
  local hg = hl.plugin.hyprglass
  local shadow   = SHADOWS == "contact" and SHADOW_RANGE or 0
  local strength = SHADOW_PERCENT
  hg.config({
    enabled = false, -- whitelist: the rules above opt windows in
    manage_window_blur = true,
    overlap_shadow = {
      range = shadow,
      color = math.floor(strength * 255 / 100 + 0.5), -- 0x000000AA
      clip = opt("shadow_clip", true) and 1 or 0,
    },
    -- v0.9.0's edge-shading settings default to on globally (refraction 0.6,
    -- chromatic aberration 0.5, fresnel 0.6, specular 0.8, lens distortion
    -- 0.5, edge thickness 0.06). Every preset below already zeroes them, so
    -- this only covers a glassed window that carries no preset tag — and it
    -- keeps the global blur-margin check honest, since that check reads these
    -- global values. Raise any of them per preset for a glass edge.
    refraction_strength  = 0.0,
    chromatic_aberration = 0.0,
    fresnel_strength     = 0.0,
    specular_strength    = 0.0,
    lens_distortion      = 0.0,
    edge_thickness       = 0.0,
  })

  if not _G.glass_theme_owned then
    -- Light themes: neutral, the frost is the wallpaper as it is. Dark
    -- themes: smoked glass — the sampled wallpaper is dimmed and slightly
    -- desaturated, bright areas dimmed further (adaptive_dim), and a black
    -- tint laid over it, so a dark translucent terminal reads as glass
    -- instead of a muddy grey over a bright wallpaper.
    local light = { brightness = 1.0, contrast = 1.0, saturation = 1.0, vibrancy = 0.0, adaptive_boost = 0.05, adaptive_dim = 0.05 }
    -- 2026-09-08: strengthened so bright wallpaper regions do not read as milky
    -- through the glass on a dark theme (Gilded Noir + the high-contrast
    -- "Death of Socrates" wallpaper — dark at top, bright figures below made
    -- panes dark up top and milky over the paint). More black tint, lower
    -- brightness, and adaptive_dim carrying the load so bright areas are pulled
    -- down toward the dark ones rather than every pane just going darker.
    local dark  = { brightness = 0.78, contrast = 1.05, saturation = 0.85, vibrancy = 0.05, adaptive_boost = 0.0, adaptive_dim = 0.45, tint_color = 0x00000077 }
    local function preset(name, blur_strength, blur_iterations)
      hg.preset(name, {
        glass_opacity = 1.0, blur_strength = blur_strength, blur_iterations = blur_iterations,
        refraction_strength = 0.0, chromatic_aberration = 0.0, fresnel_strength = 0.0,
        specular_strength = 0.0, lens_distortion = 0.0, edge_thickness = 0.0,
        light = light, dark = dark,
      })
    end
    hg.config({
      default_theme = theme_mode(),
      default_preset = "clear",
      tint_color = 0x00000000,
      light = light,
      dark = dark,
      layers = { enabled = opt("layers", true) and true or false },
    })
    if opt("layers", true) then
      for _, ns in ipairs({ "omarchy-bar", "omarchy-menu", "omarchy-image-selector", "omarchy-emojis",
                            "omarchy-clipboard", "omarchy-keyboard-panel", "omarchy-osd", "omarchy-notifications" }) do
        hg.layer(ns, { preset = "clear", mask_threshold = 0.05 })
      end
    end
    preset("clear", FROST, FROST >= 8 and 5 or 2) -- the frost
    preset("sheer", 0.5, 1)                        -- the lightest frost
    preset("crystal", 0.0, 1)                      -- no blur: a copy of the wallpaper
  end
  -- "pure": the super-clear look's preset, on every theme — the wallpaper
  -- exactly as it is: no blur, no effects and none of the theme's material
  -- (no dim, boost, tint or desaturation), so with x-ray the pane is a
  -- pixel copy of what is behind the window.
  do
    local flat = { brightness = 1.0, contrast = 1.0, saturation = 1.0, vibrancy = 0.0, vibrancy_darkness = 0.0,
                   adaptive_boost = 0.0, adaptive_dim = 0.0, tint_color = 0x00000000 }
    local pure = { glass_opacity = 1.0, blur_strength = 0.0, blur_iterations = 1,
                   refraction_strength = 0.0, chromatic_aberration = 0.0, fresnel_strength = 0.0,
                   specular_strength = 0.0, lens_distortion = 0.0, edge_thickness = 0.0,
                   light = flat, dark = flat }
    for k, v in pairs(flat) do pure[k] = v end
    hg.preset("pure", pure)
    -- "native": the look of a terminal left to itself (foot's own alpha, the
    -- wallpaper behind it, no tint), but as glass so x-ray hides the windows
    -- beneath. Hyprland's own blur can't: its xray only skips TILED windows,
    -- and ignore_opacity = false lets ~38 % of a floating window beneath show
    -- through sharp. Unblurred for now: any hyprglass blur_strength > 0 turns
    -- this backdrop near-black (2026-11-10, under investigation); add the
    -- blur here once that is fixed.
    hg.preset("native", { inherits = "pure" })
  end
end

-- ---- terminal alpha (foot.ini) --------------------------------------------
-- Applied on every load, so a theme switch (Omarchy reloads after it) puts
-- the configured alphas back; a theme shipping its own alpha wins (helper).
do
  local light = tonumber(opt("alpha_light", 0)) or 0
  local dark  = tonumber(opt("alpha_dark", 0)) or 0
  if HELPER ~= "" and (light > 0 or dark > 0) then
    hl.exec_cmd(q(HELPER) .. " apply " .. math.floor(light) .. " " .. math.floor(dark))
  end
end

-- ---- per-window looks ---------------------------------------------------------
-- glass:  on | off | <hyprglass preset name>
-- blur:   while glass is off: 1 = no Hyprland blur either, 0 = keep it
-- alpha:  terminal alpha percent, or "reset" (foot.ini's value)
-- bg:     sample the wallpaper only
local LOOK = {
  glass    = { glass = "on",            blur = 0, alpha = "reset", bg = true },
  milky    = { glass = "on",            blur = 0, alpha = MILKY,   bg = true },
  solid    = { glass = "off",           blur = 0, alpha = 100,     bg = false },
  clear    = { glass = "crystal",       blur = 0, alpha = CLEAR,   bg = true },
  pure     = { glass = "pure",          blur = 0, alpha = 0,       bg = true }, -- super clear: wallpaper and text, nothing else
  native   = { glass = "native",        blur = 0, alpha = "reset", bg = true  }, -- foot's own look, x-ray
  sheer    = { glass = "sheer",         blur = 0, alpha = "reset", bg = true },
  contrast = { glass = "high_contrast", blur = 0, alpha = "reset", bg = true },
  block    = { glass = "glass",         blur = 0, alpha = "reset", bg = true },
}
local READ_CYCLE = { "milky", "solid" }
local LOOK_CYCLE = { "clear", "pure", "sheer", "native", "contrast", "block" }
local PRESETS    = { "clear", "sheer", "high_contrast", "glass", "crystal", "pure", "native" }

-- X-ray (sample the wallpaper only) is a preset setting since hyprglass
-- v0.10.0, so every preset a look can pick gets an "<name>_xray" twin, and
-- the window default becomes the twin of the default preset: a fresh glass
-- window (no preset tag) is x-ray from its first frame, with no rule racing
-- the looks' preset tags. The shell's layers keep naming the plain preset,
-- so the bar and menus still show the windows under them. A theme that owns
-- the material can name its own default in _G.glass_default_preset.
local DEFAULT_PRESET = tostring(_G.glass_default_preset or "clear")
local function preset_for(name, bg)
  return (background and bg) and (name .. "_xray") or name
end
if HAVE_PLUGIN then
  local hg = hl.plugin.hyprglass
  -- Guarded: a hyprglass older than v0.10.0 rejects the xray preset key, and
  -- that must not stop the looks and keys below from loading.
  pcall(function()
    if background then
      for i = 1, #PRESETS do hg.preset(PRESETS[i] .. "_xray", { inherits = PRESETS[i], xray = true }) end
      if DEFAULT_PRESET ~= "clear" then
        hg.preset(DEFAULT_PRESET .. "_xray", { inherits = DEFAULT_PRESET, xray = true })
      end
    end
    hg.config({ default_preset = preset_for(DEFAULT_PRESET, true) })
  end)
end

local function tags_of(w)
  local t = w and w.tags
  if type(t) ~= "table" then return {} end
  return t
end
local function look_of(w)
  local t = tags_of(w)
  for i = 1, #t do
    local n = tostring(t[i]):match("^glass_(%a+)$")
    if n and LOOK[n] then return n end
  end
  return "glass"
end
local function tag(w, t) hl.dispatch(hl.dsp.window.tag({ tag = t, window = "address:" .. w.address })) end
local function prop(w, p, v) hl.dispatch(hl.dsp.window.set_prop({ prop = p, value = v, window = "address:" .. w.address })) end
-- foot under any app-id (the pads) takes the OSC 11 retint; other terminals
-- don't. The process name says which, the class can't.
local function runs_foot(w)
  if not w or not w.pid or w.pid <= 0 then return false end
  local f = io.open("/proc/" .. tostring(w.pid) .. "/comm")
  if not f then return false end
  local comm = (f:read("*l") or ""):gsub("%s+$", "")
  f:close()
  return comm == "foot"
end
local function foot_alpha(w, value)
  if HELPER == "" or not runs_foot(w) then return end
  hl.exec_cmd(q(HELPER) .. " alpha " .. tostring(w.pid) .. " " .. tostring(value))
end
local function notify(text)
  if not NOTIFY then return end
  hl.exec_cmd("notify-send -e -t 1200 'Glass' " .. q(text))
end

local function set_look(w, name, quiet)
  local state = look_of(w)
  local prev, next = LOOK[state] or LOOK.glass, LOOK[name] or LOOK.glass
  if state ~= "glass" then tag(w, "-glass_" .. state) end
  for i = 1, #PRESETS do
    tag(w, "-hyprglass_preset_" .. PRESETS[i])
    tag(w, "-hyprglass_preset_" .. PRESETS[i] .. "_xray")
  end
  tag(w, "-hyprglass_xray") -- the pre-v0.10.0 x-ray tag, on windows from an older version
  if next.glass == "off" then
    -- hyprglass withdraws its noblur when disabled; give it a frame before
    -- we set the property ourselves, or its withdrawal clobbers ours.
    tag(w, "+hyprglass_disabled")
    local blur = next.blur
    hl.timer(function() pcall(prop, w, "no_blur", blur) end, { timeout = 100, type = "oneshot" })
  else
    -- no_blur is hyprglass's while it is on: hand it back only on the way
    -- out of an off look, before hyprglass is re-enabled and claims it.
    if prev.glass == "off" then prop(w, "no_blur", 0) end
    tag(w, "-hyprglass_disabled")
    -- "on" is the default preset, already x-ray (see preset_for above).
    if next.glass ~= "on" then tag(w, "+hyprglass_preset_" .. preset_for(next.glass, next.bg)) end
  end
  foot_alpha(w, next.alpha)
  if name ~= "glass" then tag(w, "+glass_" .. name) end
  if not quiet then notify(name .. " — " .. tostring(w.title or w.class or ""):sub(1, 40)) end
  pcall(function() hl.dispatch(hl.dsp.event("omaglass " .. tostring(w.address) .. " " .. name)) end)
end

local function window_from(selector)
  if selector == nil then return hl.get_active_window() end
  if type(selector) == "table" then return selector end
  return hl.get_window(tostring(selector):match("^address:") and selector or ("address:" .. tostring(selector)))
end
local function cycle(list, selector)
  local w = window_from(selector)
  if not w then return end
  local state = look_of(w)
  local nxt = list[1]
  for i = 1, #list do
    if list[i] == state then nxt = list[i + 1] or "glass" break end
  end
  set_look(w, nxt)
  return nxt
end

-- A glass window: tagged by the rules above (or by a look), or a terminal
-- by class — the rule tags can lag a freshly mapped window by a frame.
local function is_glass(w)
  if not w or not w.mapped then return false end
  local t = tags_of(w)
  for i = 1, #t do
    local n = tostring(t[i]):gsub("%*$", "")
    if n == "hyprglass_enabled" or n:match("^glass_") then return true end
  end
  return type(w.class) == "string" and w.class:match(TERMINALS) ~= nil
end

local function set_all(name)
  name = LOOK[name] and name or "glass"
  local wins = hl.get_windows()
  local n = 0
  if type(wins) == "table" then
    for i = 1, #wins do
      if is_glass(wins[i]) then
        pcall(set_look, wins[i], name, true)
        n = n + 1
      end
    end
  end
  write_default(name)
  notify(string.format("%s — all windows (%d), and new ones", name, n))
  pcall(function() hl.dispatch(hl.dsp.event("omaglass all " .. name)) end)
  return n
end

-- Put the theme's remembered look on every glass window that is not in it.
local function apply_theme_default()
  local d = read_default()
  local wins = hl.get_windows()
  if type(wins) ~= "table" then return 0 end
  local n = 0
  for i = 1, #wins do
    if is_glass(wins[i]) and look_of(wins[i]) ~= d then
      pcall(set_look, wins[i], d, true)
      n = n + 1
    end
  end
  write_line(STATE_DIR .. "/applied-at", os.date("%Y-%m-%d %H:%M:%S") .. " " .. theme_name() .. " " .. d .. " " .. n)
  return n
end

-- A theme change (Omarchy reloads after it, which re-runs this file) puts
-- the theme's remembered look on every glass window; a plain reload of the
-- same theme leaves per-window choices alone. Run once the reload is done —
-- config.reloaded fires after the parse this file is part of; the timer is
-- the fallback for the injected (no reload) path.
do
  local theme = theme_name()
  write_line(DEFAULT_FILE, read_default()) -- keep the bar's mirror current
  if read_line(APPLIED_FILE) ~= theme then
    os.execute("mkdir -p " .. q(STATE_DIR))
    write_line(APPLIED_FILE, theme)
    local done = false
    local function once()
      if done then return end
      done = true
      apply_theme_default()
    end
    local sub
    sub = hl.on("config.reloaded", function()
      once()
      if sub then pcall(function() sub:remove() end) end
    end)
    live.subs[#live.subs + 1] = sub
    hl.timer(function() once() end, { timeout = 600, type = "oneshot" })
  end
end

-- New glass windows start in the default look. A short delay lets the
-- map-time rules land first (is_glass needs the tags or the class).
live.subs[#live.subs + 1] = hl.on("window.open", function(w)
  local d = read_default()
  if d == "glass" or not w then return end
  local address = w.address
  hl.timer(function()
    local ww = hl.get_window("address:" .. address)
    if ww and is_glass(ww) and look_of(ww) == "glass" then pcall(set_look, ww, d, true) end
  end, { timeout = 150, type = "oneshot" })
end)

if KEY_READ ~= "" then
  o.bind(KEY_READ, "Glass: readability (window)", function() cycle(READ_CYCLE) end)
  live.keys[#live.keys + 1] = KEY_READ
end
if KEY_LOOKS ~= "" then
  o.bind(KEY_LOOKS, "Glass: looks (window)", function() cycle(LOOK_CYCLE) end)
  live.keys[#live.keys + 1] = KEY_LOOKS
end

local function unload()
  for i = 1, #live.rules do pcall(function() live.rules[i]:set_enabled(false) end) end
  for i = 1, #live.keys do pcall(hl.unbind, live.keys[i]) end
  for i = 1, #live.subs do pcall(function() live.subs[i]:remove() end) end
  live = { rules = {}, keys = {}, subs = {} }
  _G.omaglass = nil
end

_G.omaglass = {
  version = "0.1.0",
  generation = OPTS.generation,
  have_plugin = HAVE_PLUGIN,
  shadows = SHADOWS, -- "contact" | "theme" | "flat"; Omachill leaves shadows alone when "flat"
  look = function(selector) local w = window_from(selector) return w and look_of(w) or nil end,
  set = function(name, selector, quiet) local w = window_from(selector) if w then set_look(w, name, quiet) end end,
  cycle_readability = function(selector) return cycle(READ_CYCLE, selector) end,
  cycle_looks = function(selector) return cycle(LOOK_CYCLE, selector) end,
  set_all = set_all,
  default = read_default,
  apply_theme_default = apply_theme_default,
  unload = unload,
}
