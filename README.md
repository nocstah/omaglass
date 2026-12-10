# Omaglass

Glass terminals on every Omarchy theme. A terminal becomes a frosted pane that
shows the **wallpaper** through it and never the windows beneath; an unfocused
pane lying over another window gets a slight contact shadow; and every window
has a few looks you can cycle from the bar or a key.

Companion to [Omachill](https://github.com/nocstah/omachill): chill is about
layout, glass is about material. Each works without the other.

## Install

Two steps. The frosted wallpaper-only panes and contact shadow are drawn by the
[hyprglass](https://github.com/hyprnux/hyprglass) Hyprland plugin, which has to
be compiled against your Hyprland — `hyprpm` does that. Wallpaper-only glass
(x-ray) is upstream since hyprglass v0.10.0; the contact shadow is not yet, so
until it is, use the fork:

```bash
hyprpm add https://github.com/nocstah/hyprglass && hyprpm enable hyprglass
omarchy plugin add https://github.com/nocstah/omaglass --enable
```

Without hyprglass, Omaglass still works standalone on **Hyprland 0.57+**: it
falls back automatically to Hyprland's native `acrylic` Liquid Glass blur (or
whichever `blurVariant` you pick), keeps inner rim glow and terminal alpha looks
working, and notifies you once.

To remove it:

```bash
omarchy plugin remove io.github.nocstah.omaglass
hyprpm remove hyprglass   # optional: the compositor plugin itself
```

That deletes the loader; the marked include line left in `hyprland.lua` is
inert and safe to delete, the per-theme look memory lives under
`~/.local/state/omaglass/`, and foot's `alpha` lines keep the last value the
plugin wrote, so set them to taste afterwards.

On enable the plugin writes a small loader, `~/.config/hypr/omaglass.lua`,
and appends one guarded, marked line to `~/.config/hypr/hyprland.lua` that
runs it. Hyprland rebuilds its Lua state from the config on every reload, so
that is what keeps the engine alive across reloads and theme switches. Disabling
the plugin removes the loader again.

## What it does

- **Terminals are glass**: foot, ghostty, alacritty, kitty, scratch pads
  (`pad-*`) and OmaRelay space terminals (`omarelay.terminal.*`) get the glass,
  held compositor-opaque so it shows through the terminal's own background
  alpha. The plugin sets that alpha (per light/dark theme) in foot's config and
  repaints open windows; a theme shipping its own alpha wins.
- **Unified Hybrid glass (Hyprland 0.57 + hyprglass)**:
  - **Hyprglass** drives the default smoked `glass` (luminance-adaptive
    `adaptive_dim` + wallpaper-only x-ray), `milky`, `clear`, `pure`, `sheer`,
    `liquid` (`pomme` bevel with x-ray), the shell layers, and the overlap
    `contact` shadow.
  - **Hyprland 0.57's native blur engine** powers 7 direct 1-click materials —
    **Haze**, **Acrylic** (tuned for 4K with wider curved bevel, frosted core
    and theme-matched tint), **Ice** (`frost` Voronoi cracked ice), **Prism**,
    **Drops** (rain on glass), **Aurora** (theme-coloured light curtains) and
    **Ripple** (interactive click waves) — plus popups, non-glass translucent
    windows, and standalone mode when hyprglass is absent. Clicking any native
    material switches Hyprland's blur shader live on the next frame (no reload)
    and is remembered per theme. (`heat_shimmer`, `water` and `fluid_jar` remain
    available via CLI/Lua.)
  - `special` stays off; damage margin stays >= 96 px (`size 16`, two passes)
    when hyprglass frost is heavy, or `size 10`, three passes standalone.
    Optional `proportionalBlur` enables Hyprland 0.57's smooth opacity-weighted
    shader blur blending (leave off on rotated/portrait monitors). Themes that
    ship their own blur keep it.
- **Inner rim glow** (Hyprland 0.57 `decoration:glow`), three modes. *Rim*
  (default): a crisp 135° top-left specular catch-light along the inner edge of
  glass panes (matching Hyprland's shader lighting), quieter on inactive panes,
  and excluded via `no_glow` from non-glass, `solid`, `pure` and fullscreen
  windows. *Accent*: tints the active glass edge with the theme's accent colour
  from `colors.toml`. *Off*: leaves `decoration:glow` untouched.
- **Wobble guard**: exempts active hyprglass windows from Hyprland 0.57's
  `decoration:wobble` mesh deformation so the flat glass backdrop never detaches
  while dragging; native material looks (`acrylic`, `ice`, `haze`, …) and
  `solid` still wobble normally.
- **Wallpaper only** (hyprglass x-ray, v0.10.0+): the glass is sampled from a snapshot of the desktop
  taken before any window is drawn, so windows underneath never show through.
  X-ray is a preset setting, so every preset a look uses gets an `<name>_xray`
  twin and glass windows default to the x-ray one; the shell's layers keep the
  plain preset and still show the windows under the bar and menus.
- **Shadows**, three modes. *Contact* (default): one soft shadow system on
  every theme — the focused window gets a plain shadow, an unfocused window
  that lies over another window casts a lighter one there, cut at the
  underlying window's outline, so the part resting on the desktop casts
  nothing, and a lone inactive window casts none.
  *Theme*: Hyprland's shadows exactly as the theme sets them, no contact
  shadow. *Flat*: no shadows at all.
- **Chilled windows** (Omachill) are glass too; fullscreen windows never are.
- **The bar and menus** get the same frost.
- **Looks per window, or for all**: click the bar widget for a dropdown that
  lists every look with a one-line description and marks the current one.
  "All" (the default) applies to every glass window and makes it the default
  for windows opened from then on; "Window" applies to the focused window
  only. The All choice is remembered per theme and comes back with the theme. The same looks
  are on two keys:

  | key | cycle |
  | --- | --- |
  | `SUPER + CTRL + G` | glass → milky → solid |
  | `SUPER + CTRL + ALT + G` | glass → clear → pure → sheer → haze → acrylic → ice → prism → drops → aurora → ripple → liquid |

  **Readability:** `glass` is smoked frosted glass (default); `milky` raises the
  terminal ground to `milkyAlpha` (84%) for heavy reading; `solid` is 100%
  opaque with blur and rim glow off.

  **Clear & Light:** `clear` shows the sharp wallpaper behind a tinted 45%
  ground; `pure` is raw wallpaper and text only (0% ground, no tint, no rim
  glow); `sheer` is light airy frost (`blur 5`, 2 passes).

  **Materials (1-click 4×2 grid in the dropdown):** `haze` (pearlescent sheen),
  `acrylic` (Hyprland 0.57 curved liquid-glass bevel, 4K-tuned), `ice` (Voronoi
  cracked ice), `prism` (faceted crystal dispersion), `drops` (raindrops on
  glass, static by default), `aurora` (theme-coloured light curtains, frozen by
  default), `ripple` (click/drag ripples, zero idle GPU), and `liquid`
  (hyprglass's Apple `pomme` bevel with wallpaper-only x-ray).

Every option — which windows, the frost, Hyprland 0.57's blur material tuning,
the shadows and inner rim glow, the alphas, the keys — is a widget setting
stored in `~/.config/omarchy/shell.json`. All of them are in the dropdown: click
the bar icon, then the cog (tabs Glass / Blur / Depth / Alpha / Widget); a
change applies on the spot. The same keys work from the command line, for
example:

```bash
omarchy bar set io.github.nocstah.omaglass blurVariant haze        # base native blur for popups & non-glass windows
omarchy bar set io.github.nocstah.omaglass blurIntensity 65 --json # tune Hyprland 0.57 material optical strength
omarchy bar set io.github.nocstah.omaglass glow accent             # rim | accent | off
omarchy bar set io.github.nocstah.omaglass shadows flat            # contact | theme | flat
omarchy bar set io.github.nocstah.omaglass frost 12 --json         # lighter default hyprglass frost
omarchy bar set io.github.nocstah.omaglass alphaLight 60 --json    # terminal alpha on light themes
omarchy bar set io.github.nocstah.omaglass background false --json # sample the live frame again
omarchy bar set io.github.nocstah.omaglass nativeBlur false --json # leave Hyprland's own blur to your looknfeel
```

| key | default | what |
| --- | --- | --- |
| `terminals` | `true` | foot, ghostty, alacritty, kitty, scratch pads and OmaRelay space terminals are glass |
| `background` | `true` | hyprglass looks sample the wallpaper only (x-ray) |
| `chilled` | `true` | windows chilled by Omachill are glass |
| `layers` | `true` | the bar, menus, OSD and notifications get the frost |
| `frost` | `30` | blur strength of the default hyprglass frost |
| `noWobble` | `true` | keep hyprglass panes rigid if Hyprland 0.57 window wobble is enabled |
| `nativeBlur` | `true` | tune Hyprland's own blur for popups, non-glass windows and native materials |
| `blurVariant` | `kawase` | base Hyprland 0.57 blur for popups & non-glass (`kawase`, `haze`, `acrylic`, `frost`/Ice, `prism`, `drops`, `ripple`, `aurora`) |
| `blurIntensity` | `50` | optical strength (0–100) of Hyprland 0.57 materials |
| `blurAnimate` | `false` | continuously animate `drops` and `aurora` (off = static, 0 idle GPU cost) |
| `proportionalBlur` | `false` | Hyprland 0.57 proportional blur + `render:use_shader_blur_blend` (experimental; leave off on rotated monitors) |
| `shadows` | `contact` | `contact`, `theme` or `flat` |
| `shadowRange`, `shadowStrength`, `shadowClip` | `28`, `28`, `true` | the contact shadow's reach, opacity, and whether it is cut at the underlying window |
| `glow` | `rim` | Hyprland 0.57 inner glass rim lighting: `rim`, `accent` or `off` |
| `glowRange`, `glowStrength` | `12`, `22` | reach (px) and peak opacity (%) of the inner glass rim light |
| `alphaLight`, `alphaDark` | `72`, `62` | the terminal's own background alpha per theme mode |
| `milkyAlpha`, `clearAlpha` | `84`, `45` | the milky and clear looks' terminal alpha |
| `keyReadability`, `keyLooks` | `SUPER + CTRL + G`, `SUPER + CTRL + ALT + G` | the two cycle keys |
| `notify` | `true` | a toast when a look changes |
| `hideWhenIdle` | `false` | show the widget only while a look other than glass is active |

## Themes

Nothing per theme is needed: light or dark is read from the active theme, and
Omarchy's reload after a theme switch re-applies everything. A theme that
tunes its own glass sets `_G.glass_theme_owned = true` in its `hyprland.lua`
and the plugin leaves the material to it, applying only the rules.

## Scripting

```bash
hyprctl eval 'omaglass.cycle_looks()'                 # focused window
hyprctl eval 'omaglass.set("acrylic", "0x...")'       # a window by address (switches Hyprland shader live!)
hyprctl eval 'omaglass.look()'                        # current look
hyprctl eval 'omaglass.set_all("ice")'                # every glass window, and the default for this theme
hyprctl eval 'omaglass.set_variant("aurora", 65)'     # switch Hyprland 0.57 blur material directly
hyprctl eval 'omaglass.set_glow("accent", 14, 24)'    # switch inner glass rim glow live
```

Every change emits `custom>>omaglass <address> <look>` on the event socket.

## License

MIT
