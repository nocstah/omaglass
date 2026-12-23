-- Omaglass — the engine. Hyprland Lua, loaded by the shell plugin's loader
-- (~/.config/hypr/omaglass.lua) on every config reload, and injected with
-- `hyprctl eval` for immediate effect. Re-entrant: unloads its previous
-- registration first. Everything plugin-side is guarded — the rules and
-- Hyprland 0.57 native blur materials work whether or not hyprglass is loaded.
--
-- Options arrive in _G.GLASS_OPTS (see Service.qml / manifest.json).
--
-- Unified Hybrid architecture:
--   * Readability (SUPER + CTRL + G):
--       glass  — smoked frosted glass (hyprglass x-ray + adaptive_dim, or
--                Hyprland 0.57 native blur standalone)
--       milky  — calmer frosted ground (84% alpha) for heavy reading
--       solid  — opaque theme colour; no blur, no glow
--   * Clear & Light:
--       clear  — sharp wallpaper behind a 45% tinted ground
--       pure   — raw wallpaper and text only (0% alpha, no tint, no glow)
--       sheer  — light airy frost (blur 5, 2 iterations)
--   * Materials (1-click, remembered per theme):
--       haze, acrylic, ice, prism, drops, aurora, ripple — Hyprland 0.57
--                native blur shaders, tuned for 4K and adapted to colors.toml;
--                picking one switches Hyprland's blur shader live immediately
--       liquid — hyprglass's Apple-style bevel preset (pomme) with x-ray
--   * Inner rim glow (Hyprland 0.57 decoration:glow): subtle directional glass
--     catch-light ("rim") or theme accent aura ("accent") on glass panes only
--   * Shadows: contact (focused glow + hyprglass overlap contact shadow),
--     theme (Hyprland's own), or flat (none)
--   * Wobble guard: keeps flat hyprglass backdrops rigid when Hyprland 0.57's
--     decoration:wobble is enabled, while native-blur & solid windows wobble

local OPTS = type(_G.GLASS_OPTS) == "table" and _G.GLASS_OPTS or {}
local function opt(key, default)
  local v = OPTS[key]
  if v == nil then return default end
  return v
end

-- pad-.* (scratch pads) and omarelay.terminal.* (Inapse Spaces terminals) are
-- foot terminals under custom app-ids and get glass just like plain foot.
local TERMINALS  = opt("terminal_classes", "^(foot|com\\.mitchellh\\.ghostty|Alacritty|kitty|pad-.*|omarelay\\.terminal\\..*)$")
local HELPER     = tostring(opt("helper", "")) -- bin/glass-foot, absolute path
local NOTIFY     = opt("notify", true) ~= false
local MILKY      = tonumber(opt("milky_alpha", 84)) or 84
local CLEAR      = tonumber(opt("clear_alpha", 45)) or 45
local FROST      = tonumber(opt("frost", 30)) or 30
local KEY_READ   = opt("key_readability", "SUPER + CTRL + G")
local KEY_LOOKS  = opt("key_looks", "SUPER + CTRL + ALT + G")

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end
local function rgba(hex6, alpha)
  local h = tostring(hex6 or "ffffff"):gsub("^#", ""):lower()
  if #h ~= 6 or not h:match("^%x+$") then h = "ffffff" end
  return string.format("rgba(%s%02x)", h, math.floor(clamp(tonumber(alpha) or 0, 0, 1) * 255 + 0.5))
end

local HAVE_PLUGIN = hl.plugin and hl.plugin.hyprglass and true or false

-- Legacy look names from v0.1/v0.2 saved per-theme state files map cleanly
-- onto the unified hybrid roster so upgrades never break remembered looks.
local LEGACY_LOOK = {
  native   = "clear",
  hypr     = "acrylic",
  contrast = "liquid",
  block    = "prism",
}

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
local function normalize_look(name)
  if not name then return "glass" end
  return LEGACY_LOOK[name] or name
end
local function read_default()
  return normalize_look(read_line(LOOKS_DIR .. "/" .. theme_name()) or "glass")
end
local function write_default(name)
  name = normalize_look(name)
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
-- No "+": Hyprland records a rule's tag effect verbatim and, when the rule
-- stops matching, removes "<effect>*" — so "+hyprglass_disabled" looks for
-- "+hyprglass_disabled*", never finds it, and the tag outlives fullscreen.
-- Reported upstream: https://github.com/hyprwm/Hyprland/discussions/16423
rule({ match = { fullscreen = true }, tag = "hyprglass_disabled" })

-- Standalone (no hyprglass plugin): use Hyprland's own xray on terminals when
-- background-only sampling is requested.
if not HAVE_PLUGIN and background and opt("terminals", true) then
  rule({ match = { class = TERMINALS }, xray = true })
end

-- Wobble guard (Hyprland 0.57): hyprglass renders a flat rectangle at
-- DECORATION_LAYER_BOTTOM, so spring mesh wobble detaches the window from
-- its glass backdrop. Exempt active hyprglass windows while still letting
-- Hyprland-native material looks and "solid" windows wobble cleanly.
if HAVE_PLUGIN and opt("no_wobble", true) then
  pcall(function()
    rule({ match = { tag = "hyprglass_enabled" }, no_wobble = true })
    rule({ match = { tag = "hyprglass_disabled" }, no_wobble = false })
  end)
end

-- ---- theme palette (mode + colours from colors.toml) -------------------------
local function read_theme()
  local t = { mode = "dark" }
  local f = io.open(os.getenv("HOME") .. "/.local/state/omarchy/current/theme/colors.toml")
  if not f then return t end
  for line in f:lines() do
    local m = line:match('^%s*mode%s*=%s*["\'](%a+)["\']')
    if m then t.mode = m end
    local k, hex = line:match('^%s*([%w_%-]+)%s*=%s*["\']?#([%x][%x][%x][%x][%x][%x])')
    if k and hex then t[k] = hex:lower() end
  end
  f:close()
  return t
end
local THEME = read_theme()
local function theme_mode() return THEME.mode == "light" and "light" or "dark" end
local THEME_ACCENT    = THEME.accent or THEME.blue or THEME.color4 or "7aa2f7"
local THEME_SECONDARY = THEME.magenta or THEME.color5 or THEME.cyan or THEME.color6 or THEME.selection or "7a4dff"
local THEME_BG_DARK   = THEME.darker_background or THEME.dark_background or THEME.background or "0a0e16"

-- ---- shadows -----------------------------------------------------------------
-- "contact" (default): focused window gets a wide glow, an unfocused window
-- casts hyprglass's contact shadow only where it lies over another window;
-- "theme": Hyprland's shadows as the theme sets them, no contact shadow;
-- "flat": no shadows at all.
local SHADOWS        = tostring(opt("shadows", "contact"))
local SHADOW_RANGE   = math.max(1, tonumber(opt("shadow_range", 28)) or 28)
local SHADOW_PERCENT = clamp(tonumber(opt("shadow_strength", 28)) or 28, 0, 100)
if SHADOWS == "contact" then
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

-- ---- inner rim glow (Hyprland 0.57 decoration:glow) -------------------------
-- Tactile edge lighting inside glass panes only: "rim" gives a crisp 135 deg
-- top-left specular catch-light (matching Hyprland 0.57's shader light angle),
-- "accent" tints the active glass rim with the theme's accent colour, and
-- "off" leaves decoration:glow untouched for the theme or Hyprland default.
local GLOW_MODE     = tostring(opt("glow", "rim"))
local GLOW_RANGE    = math.floor(clamp(tonumber(opt("glow_range", 12)) or 12, 4, 60) + 0.5)
local GLOW_STRENGTH = clamp(tonumber(opt("glow_strength", 22)) or 22, 0, 100)

local glow_rules_installed = false
local function ensure_glow_rules()
  if glow_rules_installed then return end
  glow_rules_installed = true
  pcall(function()
    rule({ match = { tag = "negative:hyprglass_enabled" }, no_glow = true })
    rule({ match = { tag = "glass_solid" }, no_glow = true })
    rule({ match = { tag = "glass_pure" }, no_glow = true })
    rule({ match = { fullscreen = true }, no_glow = true })
  end)
end

local function apply_glow(mode, range, strength)
  mode     = tostring(mode or "off")
  range    = math.floor(clamp(tonumber(range) or GLOW_RANGE, 4, 60) + 0.5)
  strength = clamp(tonumber(strength) or GLOW_STRENGTH, 0, 100) / 100
  if mode == "off" then
    pcall(hl.config, { decoration = { glow = { enabled = false } } })
    return
  end
  ensure_glow_rules()
  local light = theme_mode() == "light"
  local active, inactive
  if mode == "accent" then
    active   = { colors = { rgba(THEME_ACCENT, strength), rgba(THEME_SECONDARY, strength * 0.28) }, angle = 135 }
    inactive = { colors = { rgba(THEME_ACCENT, strength * 0.30), rgba(THEME_ACCENT, 0.0) }, angle = 135 }
  else -- "rim"
    if light then
      active   = { colors = { rgba("ffffff", math.min(0.70, strength * 2.1)), rgba("000000", strength * 0.38) }, angle = 135 }
      inactive = { colors = { rgba("ffffff", math.min(0.38, strength * 0.95)), rgba("000000", strength * 0.16) }, angle = 135 }
    else
      active   = { colors = { rgba("ffffff", strength), rgba("ffffff", strength * 0.20) }, angle = 135 }
      inactive = { colors = { rgba("ffffff", strength * 0.40), rgba("ffffff", strength * 0.08) }, angle = 135 }
    end
  end
  pcall(hl.config, { decoration = { glow = {
    enabled = true,
    range = range,
    render_power = 3,
    color = active,
    color_inactive = inactive,
  } } })
end

if GLOW_MODE ~= "off" and not _G.glass_theme_owned then
  apply_glow(GLOW_MODE, GLOW_RANGE, GLOW_STRENGTH)
end

-- ---- Hyprland 0.57 native blur materials ------------------------------------
-- Drives popups, translucent non-glass windows, the 1-click native material
-- looks (haze, acrylic, ice, prism, drops, aurora, ripple), and standalone
-- glass when hyprglass is absent. Tuned for 4K readability and adapted to
-- colors.toml; `special` stays off so pads never smear the desktop behind them.
local VALID_VARIANTS = {
  kawase = true, frost = true, ripple = true, drops = true, water = true,
  fluid_jar = true, prism = true, heat_shimmer = true, acrylic = true,
  aurora = true, haze = true,
}
-- Accept friendly "ice" alias for Hyprland's "frost" variant.
local function resolve_variant(name)
  local v = tostring(name or "kawase")
  if v == "ice" then v = "frost" end
  return VALID_VARIANTS[v] and v or "kawase"
end

local BASE_BLUR_VARIANT = resolve_variant(opt("blur_variant", "kawase"))
local ACTIVE_VARIANT    = BASE_BLUR_VARIANT
local BLUR_INTENSITY    = clamp(tonumber(opt("blur_intensity", 50)) or 50, 0, 100)
local BLUR_ANIMATE      = opt("blur_animate", false) == true
local PROPORTIONAL_BLUR = opt("proportional_blur", false) == true

local function apply_blur_variant(variant, intensity, animate)
  variant = resolve_variant(variant)
  local s     = clamp(tonumber(intensity) or BLUR_INTENSITY, 0, 100) / 100
  local anim  = animate == true
  local dark  = theme_mode() == "dark"
  local blur  = { variant = variant }

  if variant == "haze" then
    -- Boosted so pearlescent sheen reads clearly even behind 62%-alpha dark terminals.
    blur.haze = {
      intensity   = 0.35 + s * 0.65,
      iridescence = 0.45 + s * 0.55,
    }
  elseif variant == "acrylic" then
    -- Tuned for 4K (1.5x–2x): wider curved bevel (`bulb`) so the lens edge is
    -- visibly lush, and lower `clarity` so the interior feels frosted instead
    -- of sharp-unblurred, with Beer-Lambert tint matched to the theme.
    blur.acrylic = {
      refraction = 10 + s * 32,
      bulb       = 44 + s * 76,
      clarity    = dark and (0.18 + (1 - s) * 0.34) or (0.28 + (1 - s) * 0.38),
      aberration = 0.012 + s * 0.056,
      tint       = dark and rgba(THEME_BG_DARK, 0.22 + s * 0.24) or rgba("eef5ff", 0.08 + s * 0.14),
    }
  elseif variant == "frost" then
    blur.glass = {
      refraction = 5 + s * 15,
      size       = 60 - s * 28,
      roughness  = 0.35 + s * 0.65,
    }
  elseif variant == "prism" then
    blur.glass = {
      refraction = 4 + s * 14,
      size       = 56 - s * 24,
      roughness  = 0.30 + s * 0.60,
    }
  elseif variant == "drops" then
    blur.glass = { refraction = 6 + s * 14, size = 48, roughness = 0.40 + s * 0.60 }
    blur.drops = { speed = anim and (0.6 + s * 2.4) or 0 }
  elseif variant == "aurora" then
    blur.glass  = { refraction = 5 + s * 13, size = 56, roughness = 0.25 + s * 0.55 }
    blur.aurora = {
      speed     = anim and (0.3 + s * 1.4) or 0,
      intensity = 0.25 + s * 0.55,
      color1    = rgba(THEME_ACCENT, 0.85),
      color2    = rgba(THEME_SECONDARY, 0.85),
    }
  elseif variant == "heat_shimmer" then
    blur.glass        = { refraction = 2 + s * 10, size = 48, roughness = 0.20 + s * 0.40 }
    blur.heat_shimmer = { speed = anim and (0.4 + s * 1.6) or 0 }
  elseif variant == "ripple" then
    blur.ripple = {
      strength = 12 + s * 20,
      radius   = 280 + s * 320,
      width    = 28 + s * 24,
      duration = 0.40 + s * 0.35,
    }
  elseif variant == "water" then
    blur.water = {
      strength = 10 + s * 22,
      radius   = 18 + s * 18,
      speed    = 0.72,
      damping  = 0.94,
      duration = 8,
    }
  elseif variant == "fluid_jar" then
    blur.fluid_jar = {
      color       = rgba(THEME_ACCENT, 0.68),
      speed       = anim and (1.5 + s * 3.0) or 1.2,
      fill_amount = 0.30 + s * 0.40,
      precision   = 2,
      distortion  = 2 + s * 8,
    }
  end

  ACTIVE_VARIANT = variant
  if _G.omaglass then _G.omaglass.blur_variant = variant end
  pcall(hl.config, { decoration = { blur = blur } })
end

-- ---- the looks table (needed before initial blur setup so saved theme
--      materials restore their Hyprland 0.57 blur shader immediately) ----------
-- glass:   on | off | <hyprglass preset name>
-- blur:    while glass is off (or standalone): 1 = no Hyprland blur, 0 = keep it
-- alpha:   terminal alpha percent, or "reset" (foot.ini's value)
-- bg:      sample the wallpaper only (hyprglass x-ray)
-- variant: Hyprland 0.57 decoration:blur:variant activated live by this look
local LOOK = {
  -- Readability
  glass   = { glass = "on",      blur = 0, alpha = "reset", bg = true  },
  milky   = { glass = "on",      blur = 0, alpha = MILKY,   bg = true  },
  solid   = { glass = "off",     blur = 1, alpha = 100,     bg = false },
  -- Clear & Light
  clear   = { glass = "crystal", blur = 1, alpha = CLEAR,   bg = true  },
  pure    = { glass = "pure",    blur = 1, alpha = 0,       bg = true  },
  sheer   = { glass = "sheer",   blur = 0, alpha = "reset", bg = true  },
  -- Materials (Hyprland 0.57 native 1-click + hyprglass liquid bevel)
  haze    = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "haze"    },
  acrylic = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "acrylic" },
  ice     = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "frost"   },
  prism   = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "prism"   },
  drops   = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "drops"   },
  aurora  = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "aurora"  },
  ripple  = { glass = "off",     blur = 0, alpha = "reset", bg = false, variant = "ripple"  },
  liquid  = { glass = "pomme",   blur = 0, alpha = "reset", bg = true  },
}
local READ_CYCLE = { "milky", "solid" }
local LOOK_CYCLE = { "clear", "pure", "sheer", "haze", "acrylic", "ice", "prism", "drops", "aurora", "ripple", "liquid" }
local PRESETS    = { "clear", "sheer", "pomme", "crystal", "pure" }
local XRAY_OK    = {}

local function tags_of(w)
  local t = w and w.tags
  if type(t) ~= "table" then return {} end
  return t
end
local function look_of(w)
  local t = tags_of(w)
  for i = 1, #t do
    local n = tostring(t[i]):gsub("%*$", ""):match("^glass_(%a+)$")
    if n then
      local norm = normalize_look(n)
      if LOOK[norm] then return norm end
    end
  end
  return "glass"
end

-- Real Lua class matcher (TERMINALS is PCRE for Hyprland rules, not Lua patterns).
local function is_terminal_class(cls)
  if type(cls) ~= "string" then return false end
  return cls == "foot"
    or cls == "com.mitchellh.ghostty"
    or cls == "Alacritty"
    or cls == "kitty"
    or cls:match("^pad%-") ~= nil
    or cls:match("^omarelay%.terminal%.") ~= nil
end

local function is_glass(w)
  if not w or not w.mapped then return false end
  local t = tags_of(w)
  local has_glass = false
  for i = 1, #t do
    local n = tostring(t[i]):gsub("%*$", "")
    if n == "omaglass_ignore" then return false end
    if n == "hyprglass_enabled" or n:match("^glass_") then has_glass = true end
  end
  if has_glass then return true end
  return opt("terminals", true) and is_terminal_class(w.class)
end

-- Find any open glass window currently using a Hyprland 0.57 native material
-- look (optionally excluding one address). Used to keep single-window materials
-- intact across settings reloads and to restore BASE_BLUR_VARIANT once none remain.
local function active_window_variant(exclude_addr)
  local wins = hl.get_windows()
  if type(wins) ~= "table" then return nil end
  for i = 1, #wins do
    local ww = wins[i]
    if ww and ww.address ~= exclude_addr and is_glass(ww) then
      local spec = LOOK[look_of(ww)]
      if spec and spec.variant then return spec.variant end
    end
  end
  return nil
end

local NATIVE_BLUR_OWNED = opt("native_blur", true) and not _G.glass_theme_owned
if NATIVE_BLUR_OWNED then
  -- Keep live-blur damage margin >= 96px when hyprglass frost is heavy
  -- (1.5 * size * 2^passes); standalone without hyprglass gets a silky 3-pass blur.
  local blur_size   = (HAVE_PLUGIN and FROST >= 8) and 16 or 10
  local blur_passes = HAVE_PLUGIN and 2 or 3
  hl.config({ decoration = { blur = {
    enabled = true, special = false, size = blur_size, passes = blur_passes,
    xray = true, new_optimizations = true, ignore_opacity = false,
    vibrancy = 0.24, vibrancy_darkness = 0.15, noise = 0.015,
    contrast = 1.05, brightness = 1.0, popups = true, popups_ignorealpha = 0.4,
  } } })

  -- Restore the saved theme look's (or an open single-window material's)
  -- Hyprland 0.57 blur shader immediately on reload; standalone without
  -- hyprglass upgrades default kawase to acrylic.
  local saved_spec = LOOK[read_default()]
  local initial_variant = (saved_spec and saved_spec.variant)
    or active_window_variant(nil)
    or ((not HAVE_PLUGIN and BASE_BLUR_VARIANT == "kawase") and "acrylic")
    or BASE_BLUR_VARIANT
  apply_blur_variant(initial_variant, BLUR_INTENSITY, BLUR_ANIMATE)

  if PROPORTIONAL_BLUR then
    pcall(hl.config, {
      decoration = { blur = { proportional = true } },
      render     = { use_shader_blur_blend = true },
    })
  else
    pcall(hl.config, { decoration = { blur = { proportional = false } } })
  end
end

-- ---- the material (hyprglass) ----------------------------------------------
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
    refraction_strength  = 0.0,
    chromatic_aberration = 0.0,
    fresnel_strength     = 0.0,
    specular_strength    = 0.0,
    lens_distortion      = 0.0,
    edge_thickness       = 0.0,
  })

  if not _G.glass_theme_owned then
    -- Light themes: neutral frost. Dark themes: smoked glass with adaptive_dim
    -- pulling bright wallpaper regions down so text stays legible everywhere.
    local light = { brightness = 1.0, contrast = 1.0, saturation = 1.0, vibrancy = 0.0, adaptive_boost = 0.05, adaptive_dim = 0.05 }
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
    preset("clear", FROST, FROST >= 8 and 5 or 2) -- heavy smoked frost
    preset("sheer", 5.0, 2)                        -- light airy frost (distinct from clear & glass)
    preset("crystal", 0.0, 1)                      -- sharp wallpaper + smoked tint
  end
  -- "pure": raw untouched wallpaper behind text, on every theme.
  do
    local flat = { brightness = 1.0, contrast = 1.0, saturation = 1.0, vibrancy = 0.0, vibrancy_darkness = 0.0,
                   adaptive_boost = 0.0, adaptive_dim = 0.0, tint_color = 0x00000000 }
    local pure = { glass_opacity = 1.0, blur_strength = 0.0, blur_iterations = 1,
                   refraction_strength = 0.0, chromatic_aberration = 0.0, fresnel_strength = 0.0,
                   specular_strength = 0.0, lens_distortion = 0.0, edge_thickness = 0.0,
                   light = flat, dark = flat }
    for k, v in pairs(flat) do pure[k] = v end
    hg.preset("pure", pure)
  end

  local DEFAULT_PRESET = tostring(_G.glass_default_preset or "clear")
  if background then
    for i = 1, #PRESETS do
      if pcall(hg.preset, PRESETS[i] .. "_xray", { inherits = PRESETS[i], xray = true }) then
        XRAY_OK[PRESETS[i]] = true
      end
    end
    if DEFAULT_PRESET ~= "clear" then
      if pcall(hg.preset, DEFAULT_PRESET .. "_xray", { inherits = DEFAULT_PRESET, xray = true }) then
        XRAY_OK[DEFAULT_PRESET] = true
      end
    end
  end
  local def_preset = (background and XRAY_OK[DEFAULT_PRESET]) and (DEFAULT_PRESET .. "_xray") or DEFAULT_PRESET
  pcall(hg.config, { default_preset = def_preset })
end

-- ---- terminal alpha (foot.ini) --------------------------------------------
do
  local light = tonumber(opt("alpha_light", 0)) or 0
  local dark  = tonumber(opt("alpha_dark", 0)) or 0
  if HELPER ~= "" and (light > 0 or dark > 0) then
    hl.exec_cmd(q(HELPER) .. " apply " .. math.floor(light) .. " " .. math.floor(dark))
  end
end

-- ---- per-window looks & live material switching ------------------------------
local function preset_for(name, bg)
  return (background and bg and XRAY_OK[name]) and (name .. "_xray") or name
end
local function tag(w, t) hl.dispatch(hl.dsp.window.tag({ tag = t, window = "address:" .. w.address })) end
local function prop(w, p, v) hl.dispatch(hl.dsp.window.set_prop({ prop = p, value = v, window = "address:" .. w.address })) end

-- foot under any app-id (pads, omarelay.terminal.*) takes the OSC 11 retint.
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

-- Per-window sequence counter: cancels stale 100ms no_blur timers if the user
-- switches looks rapidly (e.g. Solid -> Acrylic/Glass within 100ms).
local look_seq = {}

local function set_look(w, name, quiet, batch)
  name = normalize_look(name)
  if not LOOK[name] then name = "glass" end
  local addr = w.address
  local seq = (look_seq[addr] or 0) + 1
  look_seq[addr] = seq

  local state = look_of(w)
  local prev, next = LOOK[state] or LOOK.glass, LOOK[name] or LOOK.glass

  -- Remove only the glass_* / hyprglass_preset_* / hyprglass_xray tags
  -- actually present on this window (2-3 dispatches instead of ~35).
  local cur_tags = tags_of(w)
  for i = 1, #cur_tags do
    local t = tostring(cur_tags[i]):gsub("%*$", "")
    if t:match("^glass_") or t:match("^hyprglass_preset_") or t == "hyprglass_xray" then
      tag(w, "-" .. t)
    end
  end

  -- 1-click native Hyprland 0.57 materials switch the compositor blur shader
  -- live on the spot (no reload needed); when the last window leaves a native
  -- material look, restore the configured base popup blur variant.
  if not batch then
    if next.variant then
      apply_blur_variant(next.variant, BLUR_INTENSITY, BLUR_ANIMATE)
    elseif prev.variant and HAVE_PLUGIN and NATIVE_BLUR_OWNED then
      local target = active_window_variant(addr) or BASE_BLUR_VARIANT
      if ACTIVE_VARIANT ~= target then
        apply_blur_variant(target, BLUR_INTENSITY, BLUR_ANIMATE)
      end
    end
  end

  if not HAVE_PLUGIN then
    -- Standalone (Hyprland 0.57 native blur): apply no_blur directly per look.
    if not batch and not next.variant and next.blur == 0 then
      local fallback = name == "sheer" and "haze" or (BASE_BLUR_VARIANT == "kawase" and "acrylic" or BASE_BLUR_VARIANT)
      apply_blur_variant(fallback, BLUR_INTENSITY, BLUR_ANIMATE)
    end
    prop(w, "no_blur", next.blur)
  elseif next.glass == "off" then
    tag(w, "+hyprglass_disabled")
    local blur = next.blur
    if prev.glass == "off" then
      -- hyprglass was already disabled on this window; apply immediately.
      prop(w, "no_blur", blur)
    else
      -- hyprglass withdraws its no_blur when disabled; wait a frame so its
      -- withdrawal doesn't clobber ours, guarded against rapid look switches
      -- or window close.
      hl.timer(function()
        if look_seq[addr] ~= seq then return end
        local live_w = hl.get_window("address:" .. addr)
        if live_w then pcall(prop, live_w, "no_blur", blur) end
      end, { timeout = 100, type = "oneshot" })
    end
  else
    if prev.glass == "off" then prop(w, "no_blur", 0) end
    tag(w, "-hyprglass_disabled")
    if next.glass ~= "on" then tag(w, "+hyprglass_preset_" .. preset_for(next.glass, next.bg)) end
  end

  foot_alpha(w, next.alpha)
  if name ~= "glass" then tag(w, "+glass_" .. name) end
  if not quiet then notify(name .. " — " .. tostring(w.title or w.class or ""):sub(1, 40)) end
  if not batch then
    pcall(function() hl.dispatch(hl.dsp.event("omaglass " .. tostring(addr) .. " " .. name)) end)
  end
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

local function set_all(name)
  name = normalize_look(name)
  if not LOOK[name] then name = "glass" end
  local spec = LOOK[name]
  if spec.variant then
    apply_blur_variant(spec.variant, BLUR_INTENSITY, BLUR_ANIMATE)
  elseif not HAVE_PLUGIN and spec.blur == 0 then
    local fallback = name == "sheer" and "haze" or (BASE_BLUR_VARIANT == "kawase" and "acrylic" or BASE_BLUR_VARIANT)
    apply_blur_variant(fallback, BLUR_INTENSITY, BLUR_ANIMATE)
  elseif HAVE_PLUGIN and NATIVE_BLUR_OWNED and ACTIVE_VARIANT ~= BASE_BLUR_VARIANT then
    -- Returning all windows to a hyprglass look restores the configured base
    -- native blur variant for popups & non-glass translucent windows.
    apply_blur_variant(BASE_BLUR_VARIANT, BLUR_INTENSITY, BLUR_ANIMATE)
  end

  local wins = hl.get_windows()
  local n = 0
  if type(wins) == "table" then
    for i = 1, #wins do
      if is_glass(wins[i]) then
        pcall(set_look, wins[i], name, true, true)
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
  local spec = LOOK[d]
  if spec and spec.variant then
    apply_blur_variant(spec.variant, BLUR_INTENSITY, BLUR_ANIMATE)
  elseif HAVE_PLUGIN and NATIVE_BLUR_OWNED and ACTIVE_VARIANT ~= BASE_BLUR_VARIANT then
    apply_blur_variant(BASE_BLUR_VARIANT, BLUR_INTENSITY, BLUR_ANIMATE)
  end
  local wins = hl.get_windows()
  if type(wins) ~= "table" then return 0 end
  local n = 0
  for i = 1, #wins do
    if is_glass(wins[i]) and look_of(wins[i]) ~= d then
      pcall(set_look, wins[i], d, true, true)
      n = n + 1
    end
  end
  write_line(STATE_DIR .. "/applied-at", os.date("%Y-%m-%d %H:%M:%S") .. " " .. theme_name() .. " " .. d .. " " .. n)
  pcall(function() hl.dispatch(hl.dsp.event("omaglass all " .. d)) end)
  return n
end

-- A theme change re-applies that theme's remembered look to every glass window;
-- a plain reload of the same theme leaves per-window choices alone.
do
  local theme = theme_name()
  write_line(DEFAULT_FILE, read_default())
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

-- New glass windows start in the default look as soon as their map-time rules
-- land (Hyprland 0.57's window.update_rules), with a 150ms fallback timer.
local pending_new = {}
local function apply_new_default(address)
  if not pending_new[address] then return end
  local d = read_default()
  if d == "glass" then pending_new[address] = nil return end
  local ww = hl.get_window("address:" .. address)
  if not ww then pending_new[address] = nil return end
  if is_glass(ww) then
    pending_new[address] = nil
    if look_of(ww) == "glass" then pcall(set_look, ww, d, true) end
  end
end
live.subs[#live.subs + 1] = hl.on("window.open", function(w)
  local d = read_default()
  if d == "glass" or not w then return end
  local address = w.address
  pending_new[address] = true
  hl.timer(function()
    apply_new_default(address)
    pending_new[address] = nil
  end, { timeout = 150, type = "oneshot" })
end)
pcall(function()
  live.subs[#live.subs + 1] = hl.on("window.update_rules", function(w)
    if w and pending_new[w.address] then apply_new_default(w.address) end
  end)
end)

if KEY_READ ~= "" then
  o.bind(KEY_READ, "Glass: readability (window)", function() cycle(READ_CYCLE) end)
  live.keys[#live.keys + 1] = KEY_READ
end
if KEY_LOOKS ~= "" then
  o.bind(KEY_LOOKS, "Glass: looks & materials (window)", function() cycle(LOOK_CYCLE) end)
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
  version = "0.2.0",
  generation = OPTS.generation,
  have_plugin = HAVE_PLUGIN,
  shadows = SHADOWS,
  blur_variant = ACTIVE_VARIANT,
  glow_mode = GLOW_MODE,
  look = function(selector) local w = window_from(selector) return w and look_of(w) or nil end,
  set = function(name, selector, quiet) local w = window_from(selector) if w then set_look(w, name, quiet) end end,
  cycle_readability = function(selector) return cycle(READ_CYCLE, selector) end,
  cycle_looks = function(selector) return cycle(LOOK_CYCLE, selector) end,
  set_all = set_all,
  set_variant = function(variant, intensity, animate)
    local v = tostring(variant or "")
    if v == "ice" then v = "frost" end
    if not VALID_VARIANTS[v] then return false end
    if intensity ~= nil then BLUR_INTENSITY = clamp(tonumber(intensity) or BLUR_INTENSITY, 0, 100) end
    if animate ~= nil then BLUR_ANIMATE = animate == true end
    apply_blur_variant(v, BLUR_INTENSITY, BLUR_ANIMATE)
    return true
  end,
  set_glow = function(mode, range, strength)
    GLOW_MODE = tostring(mode or "off")
    if range ~= nil then GLOW_RANGE = math.floor(clamp(tonumber(range) or GLOW_RANGE, 4, 60) + 0.5) end
    if strength ~= nil then GLOW_STRENGTH = clamp(tonumber(strength) or GLOW_STRENGTH, 0, 100) end
    apply_glow(GLOW_MODE, GLOW_RANGE, GLOW_STRENGTH)
    if _G.omaglass then _G.omaglass.glow_mode = GLOW_MODE end
    return true
  end,
  default = read_default,
  apply_theme_default = apply_theme_default,
  unload = unload,
}
