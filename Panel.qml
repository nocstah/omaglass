// Omaglass — the dropdown. Opened from the bar widget. Two pages:
//   looks     — a scope switch (focused window / all windows), Readability and
//               Clear & Light rows, a 1-click 4x2 Materials grid (Hyprland
//               0.57 native blur shaders + hyprglass Liquid bevel), plus quick
//               controls for Shadows and Inner rim glow.
//   settings  — every widget setting in manifest.json's schema, grouped in
//               tabs and drawn by type (toggle, slider, button group or
//               material chip grid). Changes write through `omarchy bar set`
//               and reload Hyprland on the spot.
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "io.github.nocstah.omaglass"
  ipcTarget: "io.github.nocstah.omaglass"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  // "all" | "window" — All first: the look is usually a desktop-wide choice.
  property string scope: "all"
  readonly property string currentLook: hostWidget ? String(hostWidget.look || "") : ""
  readonly property string currentTitle: hostWidget ? String(hostWidget.title || "") : ""
  readonly property string defaultLook: hostWidget ? String(hostWidget.defaultLook || "glass") : "glass"
  readonly property string activeLook: root.scope === "all" ? root.defaultLook : root.currentLook

  readonly property int milkyAlphaValue: Math.round(root.asNum(root.value("milkyAlpha"), 84))
  readonly property int clearAlphaValue: Math.round(root.asNum(root.value("clearAlpha"), 45))

  readonly property var readability: [
    { name: "glass", label: "Glass", text: "Smoked frosted glass over the wallpaper (adaptive darks, x-ray). The default." },
    { name: "milky", label: "Milky", text: "Calmer frosted ground (" + root.milkyAlphaValue + "% alpha) — halfway to solid for heavy reading." },
    { name: "solid", label: "Solid", text: "Opaque in the theme colour. Maximum readability, no blur or rim glow." },
  ]
  readonly property var clearLooks: [
    { name: "clear", label: "Clear", text: "Sharp wallpaper behind a " + root.clearAlphaValue + "% tinted ground, no blur." },
    { name: "pure",  label: "Pure",  text: "Raw wallpaper and text only — no blur, no tint, no ground." },
    { name: "sheer", label: "Sheer", text: "Light airy frost; the wallpaper stays recognisable." },
  ]
  readonly property var materials: [
    { name: "haze",    label: "Haze",    text: "Haze — pearlescent silk sheen over blur (x-ray safe, zero idle GPU)." },
    { name: "acrylic", label: "Acrylic", text: "Acrylic — Hyprland 0.57 curved liquid-glass bevel with theme-matched tint." },
    { name: "ice",     label: "Ice",     text: "Ice — Voronoi cracked-ice glass texture (x-ray safe, zero idle GPU)." },
    { name: "prism",   label: "Prism",   text: "Prism — faceted crystal dispersion across the pane (zero idle GPU)." },
    { name: "drops",   label: "Drops",   text: "Drops — raindrops on glass (static 0 GPU by default; toggle Animate in Blur)." },
    { name: "aurora",  label: "Aurora",  text: "Aurora — theme-coloured light curtains (frozen 0 GPU by default; toggle Animate)." },
    { name: "ripple",  label: "Ripple",  text: "Ripple — clean blur with interactive click/drag ripples (zero idle GPU)." },
    { name: "liquid",  label: "Liquid",  text: "Liquid — hyprglass Apple bevel (pomme) with wallpaper-only x-ray." },
  ]
  property string hoveredMaterial: ""
  readonly property string materialCaption: {
    const key = root.hoveredMaterial !== "" ? root.hoveredMaterial : root.activeLook
    for (let i = 0; i < root.materials.length; i++) {
      if (root.materials[i].name === key) return root.materials[i].text
    }
    return "1-click Hyprland 0.57 blur shaders + Liquid (x-ray); hover to inspect."
  }

  // ---- settings: the manifest's schema and defaults; `settings` (from the
  // bar widget, re-injected whenever shell.json changes) holds the overrides.
  property var manifest: ({})
  FileView {
    id: manifestFile
    path: String(Qt.resolvedUrl("manifest.json")).replace(/^file:\/\//, "")
    watchChanges: false
    printErrors: false
    onLoaded: { try { root.manifest = JSON.parse(text()) } catch (e) { root.manifest = {} } }
  }
  readonly property var schema: (manifest && manifest.barWidget && manifest.barWidget.schema) ? manifest.barWidget.schema : []
  readonly property var defaults: (manifest && manifest.barWidget && manifest.barWidget.defaults) ? manifest.barWidget.defaults : ({})
  function asBool(v, fb) {
    if (v === undefined || v === null) return fb
    if (typeof v === "boolean") return v
    const t = String(v).trim().toLowerCase()
    if (t === "true" || t === "1" || t === "on" || t === "yes") return true
    if (t === "false" || t === "0" || t === "off" || t === "no" || t === "") return false
    return fb
  }
  function asNum(v, fb) { const n = Number(v); return isFinite(n) ? n : fb }
  function value(key) {
    const s = root.settings || {}
    if (s[key] !== undefined && s[key] !== null) return s[key]
    return root.defaults ? root.defaults[key] : undefined
  }
  readonly property string shadowsRaw: String(root.value("shadows") || "contact")
  property string pendingShadows: ""
  onShadowsRawChanged: pendingShadows = ""
  readonly property string shadowsMode: pendingShadows !== "" ? pendingShadows : shadowsRaw

  readonly property string glowRaw: String(root.value("glow") || "rim")
  property string pendingGlow: ""
  onGlowRawChanged: pendingGlow = ""
  readonly property string glowMode: pendingGlow !== "" ? pendingGlow : glowRaw

  // Booleans and numbers go typed (`--json`); a bare value is stored as a
  // string, and the service would read "false" as true.
  function setOption(key, v) {
    if (!root.bar) return
    const typed = typeof v === "boolean" || typeof v === "number"
    root.bar.run("omarchy bar set io.github.nocstah.omaglass " + key + " " + Util.shellQuote(typed ? JSON.stringify(v) : String(v)) + (typed ? " --json" : ""))
  }
  readonly property color panelForeground: root.bar ? root.bar.foreground : Commons.Color.popups.text

  // ---- pages and tabs
  property string page: "looks"
  property string tab: "Glass"
  readonly property var tabs: ["Glass", "Blur", "Depth", "Alpha", "Widget"]
  readonly property var tabOf: ({
    terminals: "Glass", background: "Glass", chilled: "Glass", layers: "Glass", frost: "Glass", noWobble: "Glass",
    nativeBlur: "Blur", blurVariant: "Blur", blurIntensity: "Blur", blurAnimate: "Blur", proportionalBlur: "Blur",
    shadows: "Depth", shadowRange: "Depth", shadowStrength: "Depth", shadowClip: "Depth",
    glow: "Depth", glowRange: "Depth", glowStrength: "Depth",
    alphaLight: "Alpha", alphaDark: "Alpha", milkyAlpha: "Alpha", clearAlpha: "Alpha",
  })
  function entriesFor(t) {
    const out = []
    for (let i = 0; i < root.schema.length; i++) {
      const e = root.schema[i]
      if (!e || !e.key) continue
      if ((root.tabOf[e.key] || "Widget") === t) out.push(e)
    }
    return out
  }

  function apply(name) {
    if (!root.bar) return
    const call = root.scope === "all" ? "omaglass.set_all(" + JSON.stringify(name) + ")" : "omaglass.set(" + JSON.stringify(name) + ")"
    root.bar.run("hyprctl eval " + Util.shellQuote(call))
    if (root.scope !== "all") root.close()
  }

  function open() { root.hoveredMaterial = ""; root.controller.show(); if (hostWidget && hostWidget.refresh) hostWidget.refresh() }
  function openFromHotkey() { open() }
  function close() { root.hoveredMaterial = ""; root.controller.hide() }
  function toggle() { root.opened ? root.close() : root.open() }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        width: parent.width
        spacing: Style.space(10)

        // ---- header: title + scope (looks) / back button (settings)
        Item {
          width: parent.width
          height: Math.max(titleCol.height, root.page === "looks" ? scopeGroup.height : backButton.height)
          Column {
            id: titleCol
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)
            Text {
              textFormat: Text.PlainText
              text: root.page === "looks" ? "Glass" : "Glass settings"
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: root.page === "looks"
                ? (root.scope === "all"
                    ? "Every glass window, and new ones from now on"
                    : (root.currentLook ? root.currentTitle.substring(0, 36) : "Focused window is not a glass window"))
                : "Applied on the spot; each change reloads Hyprland's config"
              color: Commons.Color.popups.text
              opacity: 0.6
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
              width: Math.max(80, column.width - (root.page === "looks" ? scopeGroup.width : backButton.width) - Style.space(12))
            }
          }
          ButtonGroup {
            id: scopeGroup
            visible: root.page === "looks"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            options: ["Window", "All"]
            value: root.scope === "all" ? "All" : "Window"
            focusable: false
            onChanged: function(v) { root.scope = v === "All" ? "all" : "window" }
          }
          PanelActionButton {
            id: backButton
            visible: root.page === "settings"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅁"
            tooltipText: "Back to looks"
            foreground: root.panelForeground
            onClicked: root.page = "looks"
          }
        }

        // ---- settings: the tab strip
        ButtonGroup {
          visible: root.page === "settings"
          options: root.tabs
          value: root.tab
          focusable: false
          onChanged: function(v) { root.tab = v }
        }

        PanelSeparator { width: parent.width }

        // =====================================================================
        // Looks page
        // =====================================================================
        Column {
          visible: root.page === "looks"
          width: parent.width
          spacing: Style.space(8)

          Repeater {
            model: [
              { title: "Readability",   items: root.readability },
              { title: "Clear & Light", items: root.clearLooks  },
            ]
            delegate: Column {
              required property var modelData
              width: column.width
              spacing: Style.space(2)
              PanelSectionHeader { text: modelData.title }
              Repeater {
                model: modelData.items
                delegate: Rectangle {
                  id: row
                  required property var modelData
                  readonly property bool current: root.activeLook === modelData.name
                  width: column.width
                  height: rowCol.implicitHeight + Style.space(8)
                  radius: Style.space(6)
                  color: current ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.18)
                       : (rowMouse.containsMouse ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.06) : "transparent")
                  Column {
                    id: rowCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    spacing: Style.space(1)
                    Text {
                      textFormat: Text.PlainText
                      text: modelData.label + (row.current ? "  ·  current" : "")
                      color: row.current ? Commons.Color.accent : Commons.Color.popups.text
                      font.family: Style.font.family
                      font.pixelSize: Style.font.body
                      font.bold: row.current
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: modelData.text
                      color: Commons.Color.popups.text
                      opacity: 0.65
                      width: parent.width
                      wrapMode: Text.WordWrap
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                    }
                  }
                  MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.apply(modelData.name)
                  }
                }
              }
            }
          }

          // ---- 1-click Materials grid (Hyprland 0.57 shaders + hyprglass Liquid)
          Column {
            width: parent.width
            spacing: Style.space(6)
            PanelSectionHeader { text: "Materials" }
            Grid {
              columns: 4
              spacing: Style.space(6)
              width: parent.width
              Repeater {
                model: root.materials
                delegate: Rectangle {
                  id: matChip
                  required property var modelData
                  readonly property bool current: root.activeLook === modelData.name
                  width: Math.floor((column.width - Style.space(6) * 3) / 4)
                  height: Style.space(30)
                  radius: Style.space(6)
                  color: current
                    ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
                    : (matMouse.containsMouse
                        ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.11)
                        : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.05))
                  border.width: current ? 1 : 0
                  border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.60)
                  Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
                  Text {
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    text: modelData.label
                    color: matChip.current ? Commons.Color.accent : Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: matChip.current
                  }
                  MouseArea {
                    id: matMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.hoveredMaterial = modelData.name
                    onExited: if (root.hoveredMaterial === modelData.name) root.hoveredMaterial = ""
                    onClicked: root.apply(modelData.name)
                  }
                }
              }
            }
            Text {
              textFormat: Text.PlainText
              text: root.materialCaption
              color: Commons.Color.popups.text
              opacity: 0.65
              width: parent.width
              wrapMode: Text.WordWrap
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          PanelSeparator { width: parent.width }

          // ---- quick depth controls (Shadows + Hyprland 0.57 Rim glow)
          Item {
            width: parent.width
            height: Math.max(shadowsLabel.height, shadowsGroup.height)
            Column {
              id: shadowsLabel
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)
              Text {
                textFormat: Text.PlainText
                text: "Shadows"
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
              Text {
                textFormat: Text.PlainText
                text: root.shadowsMode === "flat" ? "None at all"
                    : root.shadowsMode === "theme" ? "The theme's own, no contact shadow"
                    : "Focused glow, contact shadow over windows"
                color: Commons.Color.popups.text
                opacity: 0.6
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                width: Math.max(80, column.width - shadowsGroup.width - Style.space(12))
                wrapMode: Text.WordWrap
              }
            }
            ButtonGroup {
              id: shadowsGroup
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              options: ["Contact", "Theme", "Flat"]
              value: root.shadowsMode === "flat" ? "Flat" : root.shadowsMode === "theme" ? "Theme" : "Contact"
              focusable: false
              onChanged: function(v) { const m = v.toLowerCase(); root.pendingShadows = m; root.setOption("shadows", m) }
            }
          }

          Item {
            width: parent.width
            height: Math.max(glowLabel.height, glowGroup.height)
            Column {
              id: glowLabel
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)
              Text {
                textFormat: Text.PlainText
                text: "Rim glow"
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
              Text {
                textFormat: Text.PlainText
                text: root.glowMode === "off" ? "Off (or theme's own)"
                    : root.glowMode === "accent" ? "Theme accent edge aura on glass panes"
                    : "Subtle glass catch-light on active panes"
                color: Commons.Color.popups.text
                opacity: 0.6
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                width: Math.max(80, column.width - glowGroup.width - Style.space(12))
                wrapMode: Text.WordWrap
              }
            }
            ButtonGroup {
              id: glowGroup
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              options: ["Rim", "Accent", "Off"]
              value: root.glowMode === "off" ? "Off" : root.glowMode === "accent" ? "Accent" : "Rim"
              focusable: false
              onChanged: function(v) { const m = v.toLowerCase(); root.pendingGlow = m; root.setOption("glow", m) }
            }
          }

          // ---- footer: quick jump to Blur tuning + settings cog
          Item {
            width: parent.width
            height: Math.max(tuneChip.height, settingsButton.height)
            Rectangle {
              id: tuneChip
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              height: settingsButton.height
              width: tuneChipLabel.implicitWidth + Style.space(16)
              radius: Style.space(6)
              color: tuneMouse.containsMouse
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.22)
                : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.08)
              Text {
                id: tuneChipLabel
                textFormat: Text.PlainText
                anchors.centerIn: parent
                text: "Tune materials & intensity ▸"
                color: Commons.Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              MouseArea {
                id: tuneMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.tab = "Blur"; root.page = "settings" }
              }
            }
            PanelActionButton {
              id: settingsButton
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰒓"
              tooltipText: "Settings"
              foreground: root.panelForeground
              onClicked: root.page = "settings"
            }
          }
        }

        // =====================================================================
        // Settings page: one row per schema entry of the current tab
        // =====================================================================
        Column {
          visible: root.page === "settings"
          width: parent.width
          spacing: Style.space(10)

          Repeater {
            model: root.entriesFor(root.tab)
            delegate: Column {
              id: srow
              required property var modelData
              readonly property var e: modelData
              readonly property var v: root.value(modelData.key)
              property var pending: undefined
              onVChanged: pending = undefined
              readonly property var shown: pending !== undefined ? pending : v
              readonly property bool wideEnum: srow.e.type === "enum" && (srow.e.options || []).length > 3
              width: column.width
              spacing: Style.space(2)

              // ---- boolean: label + description, switch on the right
              Item {
                visible: srow.e.type === "boolean"
                width: parent.width
                height: visible ? Math.max(bCol.implicitHeight, bSwitch.implicitHeight) + Style.space(4) : 0
                Column {
                  id: bCol
                  anchors.left: parent.left
                  anchors.right: bSwitch.left
                  anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)
                  Text {
                    textFormat: Text.PlainText
                    text: srow.e.label || srow.e.key
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                  }
                  Text {
                    textFormat: Text.PlainText
                    text: srow.e.description || ""
                    visible: text !== ""
                    color: Commons.Color.popups.text
                    opacity: 0.6
                    width: parent.width
                    wrapMode: Text.WordWrap
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }
                }
                ToggleSwitch {
                  id: bSwitch
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  checked: root.asBool(srow.shown, false)
                  foreground: root.panelForeground
                  accent: Commons.Color.accent
                  onToggled: { const next = !root.asBool(srow.shown, false); srow.pending = next; root.setOption(srow.e.key, next) }
                }
              }

              // ---- integer: label and value above a slider
              Column {
                visible: srow.e.type === "integer"
                width: parent.width
                spacing: Style.space(2)
                Item {
                  width: parent.width
                  height: iLabel.height
                  Text {
                    id: iLabel
                    textFormat: Text.PlainText
                    anchors.left: parent.left
                    text: srow.e.label || srow.e.key
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                  }
                  Text {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    text: String(Math.round(iSlider.dragging ? iSlider.liveValue : root.asNum(srow.shown, 0)))
                    color: Commons.Color.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }
                }
                PanelSlider {
                  id: iSlider
                  bar: root.bar
                  width: parent.width
                  minimum: Number(srow.e.min !== undefined ? srow.e.min : 0)
                  maximum: Number(srow.e.max !== undefined ? srow.e.max : 100)
                  step: Number(srow.e.step !== undefined ? srow.e.step : 1)
                  integer: true
                  value: root.asNum(srow.shown, Number(srow.e.min !== undefined ? srow.e.min : 0))
                  onReleased: function(x) { const n = Math.round(x); srow.pending = n; root.setOption(srow.e.key, n) }
                }
                Text {
                  textFormat: Text.PlainText
                  text: srow.e.description || ""
                  visible: text !== ""
                  color: Commons.Color.popups.text
                  opacity: 0.6
                  width: parent.width
                  wrapMode: Text.WordWrap
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              // ---- compact enum (<= 3 options): inline ButtonGroup
              Column {
                visible: srow.e.type === "enum" && !srow.wideEnum
                width: parent.width
                spacing: Style.space(2)
                Item {
                  width: parent.width
                  height: Math.max(eLabel.height, eGroup.height)
                  Text {
                    id: eLabel
                    textFormat: Text.PlainText
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: srow.e.label || srow.e.key
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                  }
                  ButtonGroup {
                    id: eGroup
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    focusable: false
                    options: (srow.e.options || []).map(function(o) { return o.label || String(o.value) })
                    value: {
                      const os = srow.e.options || []
                      for (let i = 0; i < os.length; i++)
                        if (String(os[i].value) === String(srow.shown)) return os[i].label || String(os[i].value)
                      return ""
                    }
                    onChanged: function(l) {
                      const os = srow.e.options || []
                      for (let i = 0; i < os.length; i++) {
                        if ((os[i].label || String(os[i].value)) === l) { srow.pending = os[i].value; root.setOption(srow.e.key, os[i].value); return }
                      }
                    }
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  text: srow.e.description || ""
                  visible: text !== ""
                  color: Commons.Color.popups.text
                  opacity: 0.6
                  width: parent.width
                  wrapMode: Text.WordWrap
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              // ---- wide enum (> 3 options): 4-column chip grid
              Column {
                visible: srow.wideEnum
                width: parent.width
                spacing: Style.space(6)
                Text {
                  textFormat: Text.PlainText
                  text: srow.e.label || srow.e.key
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                }
                Grid {
                  columns: 4
                  spacing: Style.space(6)
                  width: parent.width
                  Repeater {
                    model: srow.e.options || []
                    delegate: Rectangle {
                      id: chip
                      required property var modelData
                      readonly property bool selected: String(modelData.value) === String(srow.shown)
                      width: Math.floor((srow.width - Style.space(6) * 3) / 4)
                      height: Style.space(28)
                      radius: Style.space(6)
                      color: selected
                        ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.24)
                        : (chipMouse.containsMouse
                            ? Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.10)
                            : Qt.rgba(Commons.Color.popups.text.r, Commons.Color.popups.text.g, Commons.Color.popups.text.b, 0.05))
                      border.width: selected ? 1 : 0
                      border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.55)
                      Behavior on color { ColorAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
                      Text {
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: modelData.label || String(modelData.value)
                        color: chip.selected ? Commons.Color.accent : Commons.Color.popups.text
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: chip.selected
                      }
                      MouseArea {
                        id: chipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { srow.pending = modelData.value; root.setOption(srow.e.key, modelData.value) }
                      }
                    }
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  text: srow.e.description || ""
                  visible: text !== ""
                  color: Commons.Color.popups.text
                  opacity: 0.6
                  width: parent.width
                  wrapMode: Text.WordWrap
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              // ---- string (the key bindings): shown, changed from the CLI
              Column {
                visible: srow.e.type === "string"
                width: parent.width
                spacing: Style.space(2)
                Item {
                  width: parent.width
                  height: sLabel.height
                  Text {
                    id: sLabel
                    textFormat: Text.PlainText
                    anchors.left: parent.left
                    text: srow.e.label || srow.e.key
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                  }
                  Text {
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    text: String(srow.shown === undefined ? "" : srow.shown)
                    color: Commons.Color.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  text: (srow.e.description ? srow.e.description + " " : "") + "Change it with: omarchy bar set io.github.nocstah.omaglass " + srow.e.key + " \"SUPER + …\""
                  color: Commons.Color.popups.text
                  opacity: 0.6
                  width: parent.width
                  wrapMode: Text.WordWrap
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }
            }
          }
        }
      }
    }
  }
}
