// Omaglass — service half. Keeps glass.lua loaded in the running Hyprland.
//
// Same mechanism as Omachill: a `hyprctl reload` rebuilds Hyprland's Lua
// state from the config files and nothing else, so the config loads the
// engine itself —
//
//   ~/.config/hypr/omaglass.lua       written here on every start and on
//                                     every settings change: the options,
//                                     then dofile(glass.lua). Removed when
//                                     this service goes away.
//   ~/.config/hypr/hyprland.lua       one guarded line appended once (marked
//                                     block), dofile()ing the loader if it
//                                     exists. The only edit to a user file.
//
//   shell start / plugin (re)load   -> write loader, ensure the include,
//                                      `hyprctl eval dofile(loader)` for
//                                      immediate effect (retry while
//                                      Hyprland is not ready)
//   any `hyprctl reload`            -> the config re-runs the loader
//   widget settings change          -> rewrite the loader, inject again
//   plugin disabled / shell exit    -> omaglass.unload() (only our own
//                                      engine), loader removed
//
// After an inject it probes for the hyprglass plugin once and raises a
// notification if it is missing: Omaglass still runs standalone using
// Hyprland 0.57's native blur materials and inner rim glow.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Item {
  id: root
  visible: false

  // Injected by the shell after construction (see shell.qml ensureService).
  property var shell: null
  property var manifest: null
  property string omarchyPath: ""

  readonly property string pluginId: manifest && manifest.id ? String(manifest.id) : "io.github.nocstah.omaglass"

  // Our own directory, resolved from this file's URL. Deliberately NOT from
  // manifest.__sourceDir: the shell assigns `manifest` after construction and
  // bindings on it have not re-evaluated when onManifestChanged fires, so a
  // path derived from it is still "" at the moment the first inject runs.
  readonly property string sourceDir: {
    const url = Qt.resolvedUrl(".").toString()
    return url.replace(/^file:\/\//, "").replace(/\/$/, "")
  }
  readonly property string enginePath: sourceDir + "/glass.lua"
  readonly property string loaderPath: Quickshell.env("HOME") + "/.config/hypr/omaglass.lua"
  readonly property string hyprlandLua: Quickshell.env("HOME") + "/.config/hypr/hyprland.lua"

  property string lastOpts: ""
  property int attempts: 0
  property bool injected: false

  // One stamp per Service instance, handed to the engine and checked by the
  // unload below. When the shell reloads this plugin, the old instance's
  // detached `omaglass.unload()` can race the new instance's inject — and
  // when it loses, it would tear down the fresh engine's rules and keybinds.
  // With the stamp, a stale unload finds a newer engine and leaves it alone.
  readonly property string generation: String(Date.now()) + "-" + String(Math.floor(Math.random() * 1e9))

  // ---- settings -----------------------------------------------------------
  // A service gets no `settings` of its own: the widget's entry has to be
  // found in the shell's config (bar.layout.<section>[] first, then
  // plugins[]). WHERE that config can be read depends on how much of the shell
  // this plugin is handed, and an installed plugin is handed very little:
  //
  //   shell.shellConfig   the whole config -- first-party services only
  //   shell.barConfig     what an installed plugin's scoped shell exposes
  //                       (services/PluginShellApi.qml has no shellConfig at
  //                       all): the `bar` object, and only re-assigned from
  //                       syncPluginApis(), which a settings write does NOT
  //                       trigger -- so it is a snapshot, not a live view
  //   shell.json          the file `omarchy bar set` rewrites; watched below
  //
  // Until now only the first was read, so entryFor() always returned null on
  // an installed plugin and EVERY option silently kept its manifest default
  // (measured 2026-09-21: shell.json said shadowRange 29, the engine got 28).
  // It went unnoticed for as long as the stored values were the defaults. The
  // file is the one source that is always both readable and current, so it is
  // consulted before the snapshot.
  function entryIn(config) {
    if (!config) return null
    // A whole shell config, or just its `bar` object (shell.barConfig).
    const bar = config.bar && typeof config.bar === "object" ? config.bar : config
    const sections = ["left", "center", "right"]
    const layout = bar && bar.layout ? bar.layout : {}
    for (let s = 0; s < sections.length; s++) {
      const list = layout[sections[s]]
      if (!Array.isArray(list)) continue
      for (let i = 0; i < list.length; i++) {
        const e = list[i]
        if (e && (e.id === pluginId || e === pluginId)) return typeof e === "object" ? e : {}
      }
    }
    const plugins = Array.isArray(config.plugins) ? config.plugins : []
    for (let i = 0; i < plugins.length; i++) {
      const e = plugins[i]
      if (e && (e.id === pluginId || e === pluginId)) return typeof e === "object" ? e : {}
    }
    return null
  }
  function entryFor() {
    return entryIn(shell ? shell.shellConfig : null)
      || entryIn(fileConfig)
      || entryIn(shell ? shell.barConfig : null)
  }

  // shell.json as it is on disk. `omarchy bar set` (the panel writes through
  // it) rewrites the whole file, so watching it catches every settings change
  // whatever the shell hands this service.
  property var fileConfig: null
  FileView {
    id: shellConfigFile
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      let parsed = null
      try { parsed = JSON.parse(text()) } catch (e) { parsed = null }
      root.fileConfig = parsed
    }
    onLoadFailed: root.fileConfig = null
    onFileChanged: reload()
  }
  // The first injection stays with onManifestChanged below -- the file loads
  // before `manifest` is assigned, and an inject from here would run with the
  // manifest defaults still standing in. `lastOpts` empty means that first
  // injection has not happened yet. A settings change goes through a config
  // reload for the same reason the shellConfig handler does: the theme's own
  // values come back first, then the loader applies the new options on top.
  onFileConfigChanged: {
    if (!enginePath || !lastOpts) return
    if (luaOpts(readSettings()) === lastOpts) return
    inject()
    reloadAfterInject = true
  }

  // shell.json holds what `omarchy bar set` was given: a bare `true`/`45`
  // arrives as the string "true"/"45" (only `--json` stores typed values),
  // and Boolean("false") is true. Read both shapes.
  function asBool(v, fb) {
    if (v === undefined || v === null) return fb
    if (typeof v === "boolean") return v
    const t = String(v).trim().toLowerCase()
    if (t === "true" || t === "1" || t === "on" || t === "yes") return true
    if (t === "false" || t === "0" || t === "off" || t === "no" || t === "") return false
    return fb
  }
  function asNum(v, fb) { const n = Number(v); return isFinite(n) ? n : fb }

  function readSettings() {
    const d = manifest && manifest.barWidget && manifest.barWidget.defaults ? manifest.barWidget.defaults : {}
    const e = entryFor() || {}
    function pick(k, fb) { return e[k] !== undefined && e[k] !== null ? e[k] : (d[k] !== undefined ? d[k] : fb) }
    return {
      terminals: asBool(pick("terminals", true), true),
      background: asBool(pick("background", true), true),
      chilled: asBool(pick("chilled", true), true),
      layers: asBool(pick("layers", true), true),
      frost: asNum(pick("frost", 30), 30),
      noWobble: asBool(pick("noWobble", true), true),
      nativeBlur: asBool(pick("nativeBlur", true), true),
      blurVariant: String(pick("blurVariant", "kawase")),
      blurIntensity: asNum(pick("blurIntensity", 50), 50),
      blurAnimate: asBool(pick("blurAnimate", false), false),
      proportionalBlur: asBool(pick("proportionalBlur", false), false),
      shadows: String(pick("shadows", "contact")),
      shadowRange: asNum(pick("shadowRange", 28), 28),
      shadowStrength: asNum(pick("shadowStrength", 28), 28),
      shadowClip: asBool(pick("shadowClip", true), true),
      glow: String(pick("glow", "rim")),
      glowRange: asNum(pick("glowRange", 12), 12),
      glowStrength: asNum(pick("glowStrength", 22), 22),
      alphaLight: asNum(pick("alphaLight", 72), 72),
      alphaDark: asNum(pick("alphaDark", 62), 62),
      milkyAlpha: asNum(pick("milkyAlpha", 84), 84),
      clearAlpha: asNum(pick("clearAlpha", 45), 45),
      keyReadability: String(pick("keyReadability", "SUPER + CTRL + G")),
      keyLooks: String(pick("keyLooks", "SUPER + CTRL + ALT + G")),
      notify: asBool(pick("notify", true), true),
    }
  }

  function luaString(s) {
    return "\"" + String(s).replace(/\\/g, "\\\\").replace(/"/g, "\\\"").replace(/\n/g, " ") + "\""
  }

  function luaOpts(s) {
    const b = function(v) { return v ? "true" : "false" }
    return "GLASS_OPTS = { terminals = " + b(s.terminals) + ", background = " + b(s.background)
      + ", chilled = " + b(s.chilled) + ", layers = " + b(s.layers) + ", frost = " + s.frost
      + ", no_wobble = " + b(s.noWobble) + ", native_blur = " + b(s.nativeBlur)
      + ", blur_variant = " + luaString(s.blurVariant) + ", blur_intensity = " + s.blurIntensity
      + ", blur_animate = " + b(s.blurAnimate) + ", proportional_blur = " + b(s.proportionalBlur)
      + ", shadows = " + luaString(s.shadows) + ", shadow_range = " + s.shadowRange + ", shadow_strength = " + s.shadowStrength
      + ", shadow_clip = " + b(s.shadowClip)
      + ", glow = " + luaString(s.glow) + ", glow_range = " + s.glowRange + ", glow_strength = " + s.glowStrength
      + ", alpha_light = " + s.alphaLight + ", alpha_dark = " + s.alphaDark
      + ", milky_alpha = " + s.milkyAlpha + ", clear_alpha = " + s.clearAlpha
      + ", key_readability = " + luaString(s.keyReadability) + ", key_looks = " + luaString(s.keyLooks)
      + ", notify = " + b(s.notify) + ", helper = " + luaString(sourceDir + "/bin/glass-foot")
      + ", generation = " + luaString(generation) + " }"
  }

  // ---- injection ----------------------------------------------------------
  function shellQuote(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }

  // The loader Hyprland's config runs on every reload.
  function loaderText(opts) {
    return "-- Omaglass (io.github.nocstah.omaglass) — written by the shell plugin on\n"
      + "-- every start and settings change, removed when it is disabled. Loaded\n"
      + "-- from hyprland.lua so the glass engine is re-created on every\n"
      + "-- `hyprctl reload`, which rebuilds Hyprland's Lua state from scratch.\n"
      + "-- Do not edit: settings live in the bar widget (shell.json).\n"
      + opts + "\n"
      + "local engine = " + luaString(enginePath) + "\n"
      + "local f = io.open(engine, \"r\")\n"
      + "if f then f:close() dofile(engine) end\n"
  }

  // One guarded include, appended once to the user's hyprland.lua.
  readonly property string includeMarker: ">>> io.github.nocstah.omaglass"
  readonly property string includeBlock:
    "\n-- " + includeMarker + ": glass engine, re-created on every reload (line managed by the plugin) >>>\n"
    + "do local p = os.getenv(\"HOME\") .. \"/.config/hypr/omaglass.lua\"; local f = io.open(p, \"r\"); if f then f:close(); dofile(p) end end\n"
    + "-- <<< io.github.nocstah.omaglass <<<\n"

  function inject() {
    if (!enginePath) return
    if (injectProc.running) { pending = true; return }
    const opts = luaOpts(readSettings())
    lastOpts = opts
    const script =
      "set -e; printf '%s' " + shellQuote(loaderText(opts)) + " > " + shellQuote(loaderPath) + "; "
      + "if [ -f " + shellQuote(hyprlandLua) + " ] && ! grep -qF " + shellQuote(includeMarker) + " " + shellQuote(hyprlandLua) + "; then "
      + "printf '%s' " + shellQuote(includeBlock) + " >> " + shellQuote(hyprlandLua) + "; fi; "
      + "exec hyprctl eval " + shellQuote("dofile(" + luaString(loaderPath) + ")")
    injectProc.command = ["bash", "-c", script]
    injectProc.running = true
  }

  property bool pending: false
  property bool reloadAfterInject: false

  Process {
    id: injectProc
    running: false
    stdout: StdioCollector { id: injectOut; waitForEnd: true }
    onExited: function(code) {
      const out = String(injectOut.text || "").trim()
      if (code === 0 && out.indexOf("ok") === 0) {
        root.injected = true
        root.attempts = 0
        if (!root.probed) { root.probed = true; probeProc.running = true }
        if (root.reloadAfterInject) { root.reloadAfterInject = false; Quickshell.execDetached(["hyprctl", "reload"]) }
      } else {
        root.injected = false
        root.attempts += 1
        console.warn("[omaglass] inject failed (" + code + "): " + out)
        if (root.attempts < 20) retry.restart()
      }
      if (root.pending) { root.pending = false; root.inject() }
    }
  }

  // Once per service: is the hyprglass plugin loaded? Without it Omaglass
  // falls back to Hyprland 0.57 native blur — say so, once.
  property bool probed: false
  Process {
    id: probeProc
    running: false
    command: ["hyprctl", "eval", "assert(hl.plugin and hl.plugin.hyprglass, 'no hyprglass')"]
    stdout: StdioCollector { id: probeOut; waitForEnd: true }
    onExited: function(code) {
      if (code === 0 && String(probeOut.text || "").indexOf("ok") === 0) return
      Quickshell.execDetached(["omarchy-notification-send", "-u", "normal", "Omaglass: using Hyprland native glass",
        "hyprglass is not loaded — terminals are using Hyprland 0.57 native blur. Install hyprglass for per-window x-ray presets and contact shadows."])
    }
  }

  // Hyprland can still be parsing its config when the shell comes up.
  Timer {
    id: retry
    interval: 1500
    repeat: false
    onTriggered: root.inject()
  }

  // manifest (and with it sourceDir) is assigned AFTER Component.onCompleted,
  // so the first injection is driven from here, not from onCompleted.
  // First injection once the shell has handed us `shell` (settings live in
  // shell.shellConfig). manifest arrives last, so it is the trigger.
  onManifestChanged: inject()

  // Settings edited in the widget (omarchy bar set) rewrite shell.json;
  // re-inject only when the resulting options actually differ.
  Connections {
    target: root.shell
    ignoreUnknownSignals: true
    function onShellConfigChanged() {
      if (!root.enginePath) return
      if (root.luaOpts(root.readSettings()) === root.lastOpts) return
      // A settings change goes through a config reload rather than a bare
      // re-inject: the theme's own values (its shadow, for one) come back
      // first, then the loader applies the new options on top — so turning
      // an override off really restores what the theme set.
      root.inject()
      root.reloadAfterInject = true
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || !event.name) return
      if (String(event.name) === "configreloaded") root.inject()
    }
  }

  // `omarchy-shell omaglass status` / `omarchy-shell omaglass inject`
  IpcHandler {
    target: "omaglass"
    function status(): string {
      return JSON.stringify({ injected: root.injected, attempts: root.attempts, engine: root.enginePath, opts: root.lastOpts })
    }
    function inject(): string { root.inject(); return "ok" }
  }

  Component.onDestruction: {
    // Disable / remove / shell restart: leave the compositor as we found it.
    // Only OUR engine, though: on a plugin reload the replacement instance may
    // already have injected a newer one. The loader goes too: a reload after
    // this must not resurrect an engine for a plugin that was disabled or removed.
    Quickshell.execDetached(["bash", "-c",
      "rm -f " + shellQuote(loaderPath) + "; exec hyprctl eval " + shellQuote(
        "if type(omaglass) == 'table' and omaglass.unload and omaglass.generation == "
        + luaString(generation) + " then omaglass.unload() end")])
  }
}
