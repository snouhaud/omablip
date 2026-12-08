import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons

// omapop : une barre d'actions au-dessus du texte sélectionné.
//
// - La sélection primaire Wayland est surveillée (wl-paste --watch) ; une fois
//   stable, la barre s'affiche près du curseur dans une surface layer-shell qui
//   ne prend jamais le focus clavier : la fenêtre d'origine garde le focus et
//   reçoit Couper/Coller.
// - Un clic long (bouton gauche tenu sans bouger ni sélectionner) ouvre une
//   barre réduite pour coller. Hyprland transmet le clic par un raccourci
//   global non bloquant, posé à l'exécution (hyprctl eval) et reposé après
//   chaque rechargement de sa config.
// - Les actions IA passent par bin/omapop-llm (modèle local Omarchy ou serveur
//   compatible OpenAI) et affichent leur résultat sous la barre.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "")).replace(/\/$/, "")
  readonly property string llmHelper: pluginDir + "/bin/omapop-llm"
  readonly property string noteHelper: pluginDir + "/bin/omapop-note"
  readonly property string home: Quickshell.env("HOME") || ""

  readonly property int maxChars: 20000
  readonly property int leaveRadius: 180
  readonly property int longPressMaxMs: 3000
  readonly property int longPressSlop: 6

  OmapopSettings { id: cfg }
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property bool active: cfg.loaded && cfg.get("enabled")
  readonly property bool longPressOn: active && cfg.get("longPress")
  readonly property var excluded: String(cfg.get("excluded")).split(/[,\n]/).map(s => s.trim()).filter(s => s)

  readonly property var engines: ({
    duckduckgo: "https://duckduckgo.com/?q=",
    google: "https://www.google.com/search?q=",
    kagi: "https://kagi.com/search?q=",
    startpage: "https://www.startpage.com/do/search?q=",
    qwant: "https://www.qwant.com/?q=",
    ecosia: "https://www.ecosia.org/search?q="
  })
  // Noms anglais des langues, pour les consignes données au modèle.
  readonly property var languageNames: ({
    fr: "French", en: "English", de: "German", es: "Spanish", it: "Italian",
    pt: "Portuguese", nl: "Dutch", ja: "Japanese", zh: "Chinese", ar: "Arabic",
    ru: "Russian", pl: "Polish", da: "Danish", sv: "Swedish", ko: "Korean"
  })

  // ---- État --------------------------------------------------------------------
  property string pending: ""
  property string text: ""
  property var win: null
  property var mon: null
  property bool shown: false
  property bool pasteMode: false
  property string page: "main"        // "main" ou "ai"
  property real anchorX: 0
  property real anchorY: 0
  property real popX: 0
  property real popY: 0
  property var popScreen: null
  property string lastShown: ""
  property double lastHiddenAt: 0
  property var userActions: []

  property double pressAt: 0
  property var pressPos: null
  property int selSerial: 0
  property int pressSerial: 0

  // Résultat IA affiché sous la barre.
  property string aiMode: ""
  property bool aiBusy: false
  property string aiResult: ""
  property string aiError: ""
  property int aiGen: 0
  readonly property bool sticky: aiBusy || aiResult !== "" || aiError !== ""

  readonly property bool inTerminal: win !== null && (
    (win.tags || []).some(t => String(t).replace(/\*$/, "") === "terminal")
    || ["Alacritty", "kitty", "com.mitchellh.ghostty", "foot", "footclient", "org.wezfurlong.wezterm"].indexOf(win.class) >= 0)
  readonly property string trimmed: text.trim()
  readonly property bool isUrl: /^(https?:\/\/|www\.)\S+$/i.test(trimmed)
  readonly property bool isMail: /^[^\s@]+@[^\s@]+\.[a-z]{2,}$/i.test(trimmed)
  readonly property bool isPath: /^(~|\/)[^\n]*$/.test(trimmed) && trimmed.length < 4096

  // ---- Sélection primaire -------------------------------------------------------
  // wl-paste --watch reports the selection already there as soon as it starts:
  // that first line is the current state, not something the user just selected,
  // so it is skipped (otherwise the bar pops up on every shell start or resume).
  property bool watcherPrimed: false

  Process {
    id: watcher
    running: root.active
    onRunningChanged: if (running) root.watcherPrimed = false
    command: ["wl-paste", "--primary", "--type", "text", "--watch", "sh", "-c",
      "if [ \"$CLIPBOARD_STATE\" = data ]; then head -c " + (root.maxChars * 4) + " | base64 -w0; else cat >/dev/null; fi; echo"]
    stdout: SplitParser {
      onRead: line => {
        var t = ""
        try { t = line ? Qt.atob(line) : "" } catch (e) { t = "" }
        try { t = decodeURIComponent(escape(t)) } catch (e) {}
        if (!root.watcherPrimed) { root.watcherPrimed = true; return }
        root.onSelection(t)
      }
    }
    onExited: if (root.active) restartWatcher.start()
  }
  Timer { id: restartWatcher; interval: 2000; onTriggered: if (root.active) watcher.running = true }

  onActiveChanged: if (!active) hide()

  function onSelection(t) {
    if (t.trim() === "") { pending = ""; settle.stop(); return }
    selSerial++
    t = t.substring(0, maxChars)
    if (shown && t === text) return
    pending = t
    settle.restart()
    if (shown && !sticky) hide()
  }

  Timer {
    id: settle
    interval: cfg.num("settleMs", 100, 2000)
    onTriggered: if (!root.sticky) probe.running = true
  }

  // Curseur, fenêtre active et écrans, en une commande.
  readonly property var probeCommand: ["sh", "-c",
    "printf '{\"c\":%s,\"w\":%s,\"m\":%s}' \"$(hyprctl -j cursorpos)\" \"$(hyprctl -j activewindow)\" \"$(hyprctl -j monitors)\""]

  Process {
    id: probe
    command: root.probeCommand
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { return }
        root.present(d, false)
      }
    }
  }

  // ---- Clic long ------------------------------------------------------------------
  // Raccourci posé dans Hyprland ; idempotent (retire puis remet).
  readonly property string bindLua: 'hl.unbind("mouse:272"); hl.bind("mouse:272", hl.dsp.global("omapop:click"), { non_consuming = true, description = "omapop" })'

  function syncBind() {
    Quickshell.execDetached(["hyprctl", "eval", longPressOn ? bindLua : 'hl.unbind("mouse:272")'])
  }
  onLongPressOnChanged: syncBind()
  Component.onCompleted: if (cfg.loaded) syncBind()
  Connections {
    target: cfg
    function onLoadedChanged() { if (cfg.loaded) root.syncBind() }
  }

  GlobalShortcut {
    appid: "omapop"
    name: "click"
    description: "omapop: left click (long press to paste, click elsewhere to close)"
    onPressed: {
      if (root.shown && !hover.hovered) { root.hide(); return }
      root.pressAt = Date.now()
      root.pressPos = null
      root.pressSerial = root.selSerial
      if (root.longPressOn) pressProbe.running = true
    }
    onReleased: {
      if (!root.longPressOn || root.shown) return
      var dur = Date.now() - root.pressAt
      if (dur < cfg.num("longPressMs", 250, 2000) || dur > root.longPressMaxMs) return
      longPressCheck.restart()
    }
  }
  Process {
    id: pressProbe
    command: ["hyprctl", "-j", "cursorpos"]
    stdout: StdioCollector {
      onStreamFinished: { try { root.pressPos = JSON.parse(text) } catch (e) {} }
    }
  }
  Timer {
    id: longPressCheck
    interval: 150
    onTriggered: if (root.selSerial === root.pressSerial && !root.shown) releaseProbe.running = true
  }
  Process {
    id: releaseProbe
    command: root.probeCommand
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { return }
        var p = root.pressPos
        if (!p || Math.hypot(d.c.x - p.x, d.c.y - p.y) > root.longPressSlop) return
        if (root.selSerial !== root.pressSerial) return
        root.present(d, true)
      }
    }
  }

  // ---- Affichage --------------------------------------------------------------------
  function present(d, paste) {
    if (!active) return
    var w = d.w && d.w.address ? d.w : null
    if (w && excluded.indexOf(String(w.class)) >= 0) return
    if (!paste && pending === lastShown && Date.now() - lastHiddenAt < 1500) return

    var m = null
    for (var i = 0; i < (d.m || []).length; i++) {
      var c = d.m[i]
      var lw = c.width / c.scale, lh = c.height / c.scale
      if (d.c.x >= c.x && d.c.x < c.x + lw && d.c.y >= c.y && d.c.y < c.y + lh) { m = c; break }
    }
    if (!m) return
    var scr = null
    for (var j = 0; j < Quickshell.screens.length; j++)
      if (Quickshell.screens[j].name === m.name) scr = Quickshell.screens[j]
    if (!scr) return

    clearAi()
    page = "main"
    pasteMode = paste
    text = paste ? "" : pending
    win = w
    mon = m
    anchorX = d.c.x; anchorY = d.c.y
    popScreen = scr
    shown = true
    place()
    if (!paste) lastShown = text
    hideTimer.restart()
    loadUserActions.running = true
  }

  function place() {
    if (!mon) return
    var lx = anchorX - mon.x, ly = anchorY - mon.y
    var mw = mon.width / mon.scale, mh = mon.height / mon.scale
    var w = content.implicitWidth, h = content.implicitHeight
    popX = Math.max(8, Math.min(lx - w / 2, mw - w - 8))
    var above = ly - h - 14
    popY = above >= 8 ? above : Math.max(8, Math.min(ly + 24, mh - h - 8))
  }

  function hide() {
    if (!shown) return
    shown = false
    lastHiddenAt = Date.now()
    hideTimer.stop()
    clearAi()
  }

  Timer {
    id: hideTimer
    interval: cfg.num("hideAfterMs", 1500, 60000)
    onTriggered: if (hover.hovered || root.sticky) restart(); else root.hide()
  }

  // Le curseur s'éloigne : on ferme (sauf pendant une réponse IA).
  Timer {
    interval: 200
    repeat: true
    running: root.shown && !root.sticky && !hover.hovered
    onTriggered: cursorPoll.running = true
  }
  Process {
    id: cursorPoll
    command: ["hyprctl", "-j", "cursorpos"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var c = JSON.parse(text)
          if (Math.hypot(c.x - root.anchorX, c.y - root.anchorY) > root.leaveRadius) root.hide()
        } catch (e) {}
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(ev) {
      if (ev.name === "configreloaded") { root.syncBind(); return }
      if (!root.shown) return
      var own = root.win ? String(root.win.address).replace(/^0x/, "") : ""
      var data = String(ev.data).split(",")[0].replace(/^0x/, "")
      if (ev.name === "workspacev2") root.hide()
      else if (ev.name === "activewindowv2" && data !== own) root.hide()
      else if (ev.name === "closewindow" && data === own) root.hide()
    }
  }

  // ---- Actions perso : ~/.config/omapop/actions/* ------------------------------------
  // Texte sur stdin et dans $OMAPOP_TEXT ; « .replace » dans le nom = la sortie
  // remplace la sélection.
  Process {
    id: loadUserActions
    command: ["sh", "-c", "for f in \"$1\"/*; do [ -f \"$f\" ] && [ -x \"$f\" ] && printf '%s\\n' \"$f\"; done", "sh", cfg.actionsDir]
    stdout: StdioCollector {
      onStreamFinished: {
        var out = []
        text.split("\n").slice(0, 20).forEach(p => {
          if (!p) return
          var name = p.split("/").pop()
          var replace = /\.replace(\.[a-z0-9]+)?$/i.test(name)
          name = name.replace(/\.[a-z0-9]+$/i, "").replace(/\.replace$/i, "").replace(/[-_]/g, " ").substring(0, 40)
          out.push({ label: name, path: p, replace: replace })
        })
        root.userActions = out
      }
    }
  }

  // ---- Exécution ------------------------------------------------------------------------
  function run(argv) { Quickshell.execDetached(argv) }

  function notify(title, body) {
    run(["notify-send", "-a", "omapop", title, body || ""])
  }

  // Touches envoyées à la surface qui a le focus clavier, en deux temps comme
  // le copier-coller universel d'Omarchy (Hyprland 0.57, config Lua).
  function keysLua(mods, key) {
    var k = "{ mods = \"" + mods + "\", key = \"" + key + "\", state = "
    return "hl.dispatch(hl.dsp.send_key_state(" + k + "\"down\" }))"
      + "; hl.timer(function() hl.dispatch(hl.dsp.send_key_state(" + k + "\"up\" })) end, { timeout = 50, type = \"oneshot\" })"
  }
  function shortcut(mods, key) { run(["hyprctl", "eval", keysLua(mods, key)]) }
  function pasteKeys() { return inTerminal ? "CTRL SHIFT" : "CTRL" }

  function replaceWith(s) {
    run(["sh", "-c", "printf '%s' \"$1\" | wl-copy && sleep 0.08 && hyprctl eval \"$2\"",
         "sh", s, keysLua(pasteKeys(), "V")])
  }

  function act(id, data) {
    var t = text
    var keep = false
    switch (id) {
    case "copy": run(["wl-copy", "--", t]); break
    case "cut": shortcut("CTRL", "X"); break
    case "paste": shortcut(pasteKeys(), "V"); break
    case "pasteplain":
      run(["sh", "-c", "t=$(wl-paste -n --type 'text/plain;charset=utf-8' 2>/dev/null || wl-paste -n --type text/plain 2>/dev/null) || exit 0; printf '%s' \"$t\" | wl-copy --type text/plain && sleep 0.08 && hyprctl eval \"$1\"",
           "sh", keysLua(pasteKeys(), "V")])
      break
    case "search": {
      var base = engines[cfg.get("searchEngine")] || engines.duckduckgo
      run(["xdg-open", base + encodeURIComponent(trimmed)])
      break
    }
    case "translate":
      run(["xdg-open", "https://translate.google.com/?sl=auto&tl=" + encodeURIComponent(cfg.get("translateTo"))
        + "&op=translate&text=" + encodeURIComponent(trimmed)])
      break
    case "open": run(["xdg-open", /^www\./i.test(trimmed) ? "https://" + trimmed : trimmed]); break
    case "mail": run(["xdg-open", "mailto:" + trimmed]); break
    case "path": run(["xdg-open", trimmed.replace(/^~/, home)]); break
    case "upper": replaceWith(t.toUpperCase()); break
    case "lower": replaceWith(t.toLowerCase()); break
    case "count": {
      var words = t.trim().split(/\s+/).filter(x => x).length
      notify(strings.t("count.title"), strings.t("count.body")
        .arg(Commons.I18n.formatNumber(words)).arg(Commons.I18n.formatNumber(t.length))
        .arg(Commons.I18n.formatNumber(t.split("\n").length)))
      break
    }
    case "editor":
      run(["sh", "-c", "d=\"${XDG_CACHE_HOME:-$HOME/.cache}/omapop\"; mkdir -p \"$d\" && f=\"$d/selection-$(date +%Y%m%d-%H%M%S).txt\" && printf '%s' \"$2\" > \"$f\" && exec \"$1\" \"$f\"",
           "sh", String(cfg.get("editor")).trim() || "kakko", t])
      break
    case "obsidian": noteProc.add(t); break
    case "aipage": page = "ai"; keep = true; break
    case "back": page = "main"; keep = true; break
    case "ai": startAi(data); keep = true; break
    case "user": {
      if (data.replace)
        run(["sh", "-c", "export OMAPOP_TEXT=\"$3\"; out=$(printf '%s' \"$3\" | \"$1\") && printf '%s' \"$out\" | wl-copy && sleep 0.08 && hyprctl eval \"$2\"",
             "sh", data.path, keysLua(pasteKeys(), "V"), t])
      else
        run(["sh", "-c", "export OMAPOP_TEXT=\"$2\"; printf '%s' \"$2\" | \"$1\"", "sh", data.path, t])
      break
    }
    }
    if (!keep) hide()
  }

  // ---- Obsidian ------------------------------------------------------------------------
  Process {
    id: noteProc
    function add(t) {
      if (running) return
      command = ["sh", root.noteHelper, String(cfg.get("obsidianVault")).trim(), String(cfg.get("obsidianNote")).trim(), t]
      running = true
    }
    stdout: StdioCollector { id: noteOut }
    stderr: StdioCollector { id: noteErr }
    onExited: code => {
      // Laisse les collecteurs finir de lire avant d'interpréter le résultat.
      Qt.callLater(() => {
        if (code === 0) {
          root.notify(strings.t("obsidian.added"), noteOut.text.trim().split("/").pop())
        } else {
          var e = noteErr.text.trim().split("\n")[0]
          root.notify(strings.t("obsidian.failed"), e === "novault" ? strings.t("obsidian.novault")
            : e === "badnote" ? strings.t("obsidian.badnote") : e)
        }
      })
    }
  }

  // ---- IA --------------------------------------------------------------------------------
  function clearAi() {
    aiGen++
    if (aiProc.running) aiProc.running = false
    aiBusy = false
    aiResult = ""
    aiError = ""
    aiMode = ""
  }

  function startAi(mode) {
    clearAi()
    aiMode = mode
    aiBusy = true
    var to = cfg.get("translateTo"), alt = cfg.get("translateAlt")
    aiProc.gen = aiGen
    aiProc.command = ["sh", llmHelper, mode,
      languageNames[to] || to, languageNames[alt] || alt,
      cfg.get("aiProvider"),
      String(cfg.get("aiEndpoint")).trim(), String(cfg.get("aiModel")).trim(),
      String(cfg.get("aiKeyEnv")).trim(),
      String(cfg.get("ollamaHost")).trim() || "http://127.0.0.1:11434",
      cfg.get("ollamaStart") ? "1" : "0", text]
    aiProc.running = true
  }

  Process {
    id: aiProc
    property int gen: 0
    stdout: StdioCollector { id: aiOut }
    stderr: StdioCollector { id: aiErr }
    onExited: code => {
      var g = gen
      Qt.callLater(() => {
        if (g !== root.aiGen) return
        root.aiBusy = false
        if (code === 0 && aiOut.text.trim() !== "") {
          root.aiResult = aiOut.text.substring(0, 40000)
        } else {
          var lines = aiErr.text.trim().split("\n")
          var key = lines[0]
          root.aiError = key === "nomodel" ? strings.t("ai.nomodel")
            : key === "noollama" ? strings.t("ai.noollama")
            : key === "ollamamodel" ? strings.t("ai.ollamamodel")
            : key === "starting" ? strings.t("ai.starting")
            : key === "empty" ? strings.t("ai.empty")
            : strings.t("ai.failed").arg((lines.slice(1).join(" ") || key || ("exit " + code)).substring(0, 300))
        }
      })
    }
  }

  // ---- Liste des actions --------------------------------------------------------------------
  readonly property var actions: {
    var l = []
    var on = id => cfg.actionOn(id)
    if (pasteMode) {
      l.push({ id: "paste", label: strings.t("action.paste") })
      if (!inTerminal) l.push({ id: "pasteplain", label: strings.t("action.pastePlain") })
      return l
    }
    if (page === "ai") {
      l.push({ id: "back", label: "‹" })
      l.push({ id: "ai", data: "translate", label: strings.t("ai.translate") })
      l.push({ id: "ai", data: "rephrase", label: strings.t("ai.rephrase") })
      l.push({ id: "ai", data: "fix", label: strings.t("ai.fix") })
      l.push({ id: "ai", data: "summarize", label: strings.t("ai.summarize") })
      return l
    }
    if (on("links")) {
      if (isUrl) l.push({ id: "open", label: strings.t("action.open") })
      if (isMail) l.push({ id: "mail", label: strings.t("action.mail") })
      if (isPath) l.push({ id: "path", label: strings.t("action.open") })
    }
    if (on("copy")) l.push({ id: "copy", label: strings.t("action.copy") })
    if (on("cut") && !inTerminal) l.push({ id: "cut", label: strings.t("action.cut") })
    if (on("paste")) l.push({ id: "paste", label: strings.t("action.paste") })
    if (on("search")) l.push({ id: "search", label: strings.t("action.search") })
    if (on("translate")) l.push({ id: "translate", label: strings.t("action.translate") })
    if (on("ai")) l.push({ id: "aipage", label: strings.t("action.ai") })
    if (on("case") && !inTerminal) {
      l.push({ id: "upper", label: "ABC" })
      l.push({ id: "lower", label: "abc" })
    }
    if (on("count")) l.push({ id: "count", label: "#" })
    if (on("editor")) l.push({ id: "editor", label: strings.t("action.editor").arg(String(cfg.get("editor")).trim() || "kakko") })
    if (on("obsidian")) l.push({ id: "obsidian", label: "Obsidian" })
    if (on("user")) userActions.forEach(a => l.push({ id: "user", label: a.label, data: a }))
    return l
  }

  // ---- Apparence ---------------------------------------------------------------------------
  readonly property color bg: Commons.Color.popups.background
  readonly property color fg: Commons.Color.popups.text
  readonly property color accent: Commons.Color.accent
  readonly property color border: Commons.Color.popups.border
  readonly property color hoverFill: Style.selectionFillFor(fg, accent)
  readonly property color urgent: Commons.Color.urgent

  component Chip: Item {
    id: chip
    property string label: ""
    property bool separator: false
    signal activated()
    implicitWidth: chipText.implicitWidth + Style.space(20)
    implicitHeight: Style.space(28)
    Rectangle {
      anchors.fill: parent
      radius: Math.min(Style.cornerRadius, Style.space(6))
      color: chipMouse.containsMouse ? root.hoverFill : "transparent"
    }
    Rectangle {
      visible: chip.separator
      width: 1; height: parent.height * 0.5
      anchors.verticalCenter: parent.verticalCenter
      color: root.fg
      opacity: 0.25
    }
    Text {
      id: chipText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: chip.label
      color: chipMouse.containsMouse ? root.accent : root.fg
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
    MouseArea {
      id: chipMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: chip.activated()
    }
  }

  PanelWindow {
    id: panel
    visible: root.shown && root.popScreen !== null
    screen: root.popScreen
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "omapop"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; left: true }
    margins { left: root.popX; top: root.popY }
    implicitWidth: Math.max(1, content.implicitWidth)
    implicitHeight: Math.max(1, content.implicitHeight)

    Column {
      id: content
      spacing: Style.space(6)
      onImplicitHeightChanged: root.place()
      onImplicitWidthChanged: root.place()

      HoverHandler { id: hover }

      Rectangle {
        id: barRect
        implicitWidth: row.implicitWidth + Style.space(8)
        implicitHeight: Style.space(36)
        radius: Math.min(Style.cornerRadius, Style.space(8))
        color: root.bg
        border.color: root.border
        border.width: 1

        Row {
          id: row
          anchors.centerIn: parent
          Repeater {
            model: root.actions
            delegate: Chip {
              required property var modelData
              required property int index
              label: modelData.label
              separator: index > 0
              onActivated: root.act(modelData.id, modelData.data)
            }
          }
        }
      }

      // Réponse IA.
      Rectangle {
        id: card
        visible: root.sticky
        width: Math.max(barRect.implicitWidth, Style.space(420))
        implicitHeight: visible ? cardCol.implicitHeight + Style.space(20) : 0
        radius: barRect.radius
        color: root.bg
        border.color: root.border
        border.width: 1

        Column {
          id: cardCol
          x: Style.space(10); y: Style.space(10)
          width: parent.width - Style.space(20)
          spacing: Style.space(8)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.aiBusy ? strings.t("ai.working").arg(strings.t("ai." + root.aiMode))
              : root.aiError !== "" ? strings.t("ai.error") : strings.t("ai." + root.aiMode)
            color: root.aiError !== "" ? root.urgent : root.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Flickable {
            width: parent.width
            height: Math.min(resultText.implicitHeight, Style.space(320))
            contentHeight: resultText.implicitHeight
            clip: true
            visible: !root.aiBusy
            Text {
              id: resultText
              width: parent.width
              textFormat: Text.PlainText
              text: root.aiError !== "" ? root.aiError : root.aiResult
              wrapMode: Text.Wrap
              color: root.fg
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
          }

          Row {
            spacing: 0
            Chip {
              visible: root.aiResult !== "" && !root.inTerminal
              label: strings.t("ai.replace")
              onActivated: { var r = root.aiResult; root.hide(); root.replaceWith(r) }
            }
            Chip {
              visible: root.aiResult !== ""
              label: strings.t("action.copy")
              onActivated: { root.run(["wl-copy", "--", root.aiResult]); root.hide() }
            }
            Chip {
              label: root.aiBusy ? strings.t("ai.cancel") : strings.t("ai.close")
              onActivated: root.hide()
            }
          }
        }
      }
    }
  }
}
