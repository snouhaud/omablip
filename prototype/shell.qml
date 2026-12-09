// omablip — prototype de barre d'actions sur la sélection, pour Omarchy / Hyprland.
// Lancement : qs -p ~/Work/omablip/prototype/shell.qml
//
// Principe : on surveille la sélection primaire Wayland (wl-paste --watch),
// on attend qu'elle se stabilise, puis on affiche une barre d'actions près du
// curseur, dans une surface layer-shell qui ne prend jamais le focus clavier
// (la fenêtre d'origine reste active, donc Couper/Coller lui sont envoyés).
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

ShellRoot {
  id: root

  // ---- Réglages du prototype -------------------------------------------
  readonly property int settleMs: 350          // stabilité avant affichage
  readonly property int hideAfterMs: 5000      // disparition si pas survolé
  readonly property int leaveRadius: 180       // px logiques avant fermeture
  readonly property int maxChars: 20000
  readonly property string searchUrl: "https://duckduckgo.com/?q="
  readonly property string translateUrl: "https://translate.google.com/?sl=auto&tl=fr&op=translate&text="
  // Applis dont on ignore la sélection (gestionnaires de mots de passe...).
  readonly property var excluded: ["org.keepassxc.KeePassXC", "KeePassXC", "1Password",
    "Bitwarden", "com.bitwarden.desktop", "keepass-picker"]
  readonly property var terminals: ["Alacritty", "kitty", "com.mitchellh.ghostty", "foot",
    "footclient", "org.wezfurlong.wezterm", "Ghostty"]

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string userActionsDir: home + "/.config/omablip/actions"

  // ---- État ---------------------------------------------------------------
  property string pending: ""      // dernière sélection reçue
  property string text: ""         // sélection affichée
  property var win: null           // fenêtre active au moment de l'affichage
  property bool shown: false
  property real anchorX: 0         // position du curseur à l'affichage
  property real anchorY: 0
  property real popX: 0
  property real popY: 0
  property var popScreen: null
  property string lastShown: ""
  property double lastHiddenAt: 0
  property var userActions: []
  property bool pasteMode: false   // barre ouverte par un clic long

  // Clic long : appui sur le bouton gauche transmis par Hyprland (raccourci
  // global non bloquant, voir `omablip start`).
  readonly property int longPressMs: 500
  readonly property int longPressMaxMs: 3000
  readonly property int longPressSlop: 6       // px de mouvement tolérés
  property double pressAt: 0
  property var pressPos: null
  property int selSerial: 0        // incrémenté à chaque nouvelle sélection
  property int pressSerial: 0

  readonly property bool inTerminal: win !== null && (terminals.indexOf(win.class) >= 0
    || (win.tags || []).some(t => String(t).replace(/\*$/, "") === "terminal"))
  readonly property string trimmed: text.trim()
  readonly property bool isUrl: /^(https?:\/\/|www\.)\S+$/i.test(trimmed)
  readonly property bool isMail: /^[^\s@]+@[^\s@]+\.[a-z]{2,}$/i.test(trimmed)
  readonly property bool isPath: /^(~|\/)[^\n]*$/.test(trimmed) && trimmed.length < 4096

  // ---- Surveillance de la sélection primaire ------------------------------
  // Une ligne par changement : base64 du texte (vide si sélection effacée).
  Process {
    id: watcher
    running: true
    command: ["wl-paste", "--primary", "--type", "text", "--watch", "sh", "-c",
      "if [ \"$CLIPBOARD_STATE\" = data ]; then head -c " + (root.maxChars * 4) + " | base64 -w0; else cat >/dev/null; fi; echo"]
    stdout: SplitParser {
      onRead: line => {
        var t = ""
        try { t = line ? Qt.atob(line) : "" } catch (e) { t = "" }
        // Qt.atob renvoie des octets latin1 : on redécode en UTF-8.
        try { t = decodeURIComponent(escape(t)) } catch (e) {}
        root.onSelection(t)
      }
    }
    onExited: restartWatcher.start()
  }
  Timer { id: restartWatcher; interval: 1000; onTriggered: watcher.running = true }

  function onSelection(t) {
    if (t.trim() === "") { pending = ""; settle.stop(); return }
    selSerial++
    t = t.substring(0, maxChars)
    if (shown && t === text) return
    pending = t
    settle.restart()
    if (shown) hide()
  }

  Timer {
    id: settle
    interval: root.settleMs
    onTriggered: probe.running = true
  }

  // Curseur + fenêtre active + écrans, en une seule commande.
  Process {
    id: probe
    command: ["sh", "-c",
      "printf '{\"c\":%s,\"w\":%s,\"m\":%s}' \"$(hyprctl -j cursorpos)\" \"$(hyprctl -j activewindow)\" \"$(hyprctl -j monitors)\""]
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { return }
        root.present(d, false)
      }
    }
  }

  // ---- Clic long ----------------------------------------------------------------
  GlobalShortcut {
    appid: "omablip"
    name: "click"
    description: "omablip : clic gauche (détection du clic long)"
    onPressed: {
      root.pressAt = Date.now()
      root.pressPos = null
      root.pressSerial = root.selSerial
      pressProbe.running = true
    }
    onReleased: {
      var dur = Date.now() - root.pressAt
      if (root.shown || dur < root.longPressMs || dur > root.longPressMaxMs) return
      // Laisse le temps à une sélection annoncée au relâchement d'arriver.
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
    command: probe.command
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

  function present(d, paste) {
    var w = d.w && d.w.address ? d.w : null
    if (w && excluded.indexOf(w.class) >= 0) return
    // Une appli qui ré-annonce la même sélection juste après fermeture.
    if (!paste && pending === lastShown && Date.now() - lastHiddenAt < 1500) return

    var mon = null
    for (var i = 0; i < d.m.length; i++) {
      var m = d.m[i]
      var lw = m.width / m.scale, lh = m.height / m.scale
      if (d.c.x >= m.x && d.c.x < m.x + lw && d.c.y >= m.y && d.c.y < m.y + lh) { mon = m; break }
    }
    if (!mon) return
    var scr = null
    for (var j = 0; j < Quickshell.screens.length; j++)
      if (Quickshell.screens[j].name === mon.name) scr = Quickshell.screens[j]
    if (!scr) return

    pasteMode = paste
    text = paste ? "" : pending
    win = w
    anchorX = d.c.x; anchorY = d.c.y
    popScreen = scr
    var lx = d.c.x - mon.x, ly = d.c.y - mon.y
    var mw = mon.width / mon.scale
    popX = Math.max(8, Math.min(lx - bar.implicitWidth / 2, mw - bar.implicitWidth - 8))
    popY = ly - bar.implicitHeight - 14
    if (popY < 8) popY = ly + 24
    shown = true
    if (!paste) lastShown = text
    hideTimer.restart()
    loadUserActions.running = true
  }

  function hide() {
    if (!shown) return
    shown = false
    lastHiddenAt = Date.now()
    hideTimer.stop()
  }

  Timer {
    id: hideTimer
    interval: root.hideAfterMs
    onTriggered: if (!hover.hovered) root.hide(); else restart()
  }

  // Fermeture quand le curseur s'éloigne.
  Timer {
    interval: 200
    repeat: true
    running: root.shown && !hover.hovered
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

  // Changement de fenêtre / workspace : on ferme.
  Connections {
    target: Hyprland
    function onRawEvent(ev) {
      if (!root.shown) return
      var own = root.win ? String(root.win.address).replace(/^0x/, "") : ""
      if (ev.name === "workspacev2") root.hide()
      else if (ev.name === "activewindowv2" && String(ev.data).replace(/^0x/, "") !== own) root.hide()
      else if (ev.name === "closewindow" && String(ev.data).replace(/^0x/, "") === own) root.hide()
    }
  }

  // ---- Actions utilisateur : ~/.config/omablip/actions/* (exécutables) -------
  // Le texte arrive sur stdin et dans $OMABLIP_TEXT. Si le nom du fichier
  // finit par ".replace", la sortie standard remplace la sélection.
  Process {
    id: loadUserActions
    command: ["sh", "-c", "for f in \"$1\"/*; do [ -f \"$f\" ] && [ -x \"$f\" ] && printf '%s\\n' \"$f\"; done", "sh", root.userActionsDir]
    stdout: StdioCollector {
      onStreamFinished: {
        var out = []
        text.split("\n").forEach(p => {
          if (!p) return
          var name = p.split("/").pop()
          var replace = /\.replace$/.test(name)
          name = name.replace(/\.replace$/, "").replace(/\.[a-z0-9]+$/i, "").replace(/[-_]/g, " ")
          out.push({ label: name, path: p, replace: replace })
        })
        root.userActions = out
      }
    }
  }

  // ---- Exécution ------------------------------------------------------------
  function run(argv) { Quickshell.execDetached(argv) }

  // Hyprland 0.57 (config Lua) : `hyprctl dispatch` attend du Lua. On envoie
  // la touche à la surface qui a le focus clavier (la barre ne le prend
  // jamais), en deux temps down/up comme le fait Omarchy (clipboard.lua).
  function keysLua(mods, key) {
    var k = "{ mods = \"" + mods + "\", key = \"" + key + "\", state = "
    return "hl.dispatch(hl.dsp.send_key_state(" + k + "\"down\" }))"
      + "; hl.timer(function() hl.dispatch(hl.dsp.send_key_state(" + k + "\"up\" })) end, { timeout = 50, type = \"oneshot\" })"
  }

  function shortcut(mods, key) {
    run(["hyprctl", "eval", keysLua(mods, key)])
  }

  function pasteKeys() { return inTerminal ? "CTRL SHIFT" : "CTRL" }

  // Remplace la sélection par `s` : presse-papiers puis Ctrl+V.
  function replaceWith(s) {
    run(["sh", "-c", "printf '%s' \"$1\" | wl-copy && sleep 0.08 && hyprctl eval \"$2\"",
         "sh", s, keysLua(pasteKeys(), "V")])
  }

  function act(id, extra) {
    var t = text
    hide()
    switch (id) {
    case "copy": run(["wl-copy", "--", t]); break
    case "cut": shortcut("CTRL", "X"); break
    case "paste": shortcut(pasteKeys(), "V"); break
    // Ctrl+Shift+V n'est « sans format » que dans les navigateurs : on retire
    // nous-mêmes la mise en forme (ne garder que text/plain), puis Ctrl+V.
    case "pasteplain":
      run(["sh", "-c", "t=$(wl-paste -n --type 'text/plain;charset=utf-8' 2>/dev/null || wl-paste -n --type text/plain 2>/dev/null) || exit 0; printf '%s' \"$t\" | wl-copy --type text/plain && sleep 0.08 && hyprctl eval \"$1\"",
           "sh", keysLua(pasteKeys(), "V")])
      break
    case "search": run(["xdg-open", searchUrl + encodeURIComponent(t.trim())]); break
    case "translate": run(["xdg-open", translateUrl + encodeURIComponent(t.trim())]); break
    case "open": run(["xdg-open", /^www\./i.test(trimmed) ? "https://" + trimmed : trimmed]); break
    case "mail": run(["xdg-open", "mailto:" + trimmed]); break
    case "path": run(["xdg-open", trimmed.replace(/^~/, home)]); break
    case "upper": replaceWith(t.toUpperCase()); break
    case "lower": replaceWith(t.toLowerCase()); break
    case "count": {
      var words = t.trim().split(/\s+/).filter(x => x).length
      run(["notify-send", "-a", "omablip", "Comptage",
        words + " mots · " + t.length + " caractères · " + t.split("\n").length + " lignes"])
      break
    }
    case "user": {
      var a = extra
      if (a.replace)
        run(["sh", "-c", "export OMABLIP_TEXT=\"$4\"; out=$(printf '%s' \"$4\" | \"$1\") && printf '%s' \"$out\" | wl-copy && sleep 0.08 && hyprctl eval \"$2\"",
             "sh", a.path, keysLua(pasteKeys(), "V"), "", t])
      else
        run(["sh", "-c", "export OMABLIP_TEXT=\"$2\"; printf '%s' \"$2\" | \"$1\"", "sh", a.path, t])
      break
    }
    }
  }

  readonly property var actions: {
    var l = []
    if (pasteMode) {
      l.push({ id: "paste", label: "Coller" })
      if (!inTerminal) l.push({ id: "pasteplain", label: "Coller sans format" })
      return l
    }
    if (isUrl) l.push({ id: "open", label: "Ouvrir" })
    if (isMail) l.push({ id: "mail", label: "Écrire" })
    if (isPath) l.push({ id: "path", label: "Ouvrir" })
    l.push({ id: "copy", label: "Copier" })
    if (!inTerminal) l.push({ id: "cut", label: "Couper" })
    l.push({ id: "paste", label: "Coller" })
    l.push({ id: "search", label: "Chercher" })
    l.push({ id: "translate", label: "Traduire" })
    if (!inTerminal) { l.push({ id: "upper", label: "ABC" }); l.push({ id: "lower", label: "abc" }) }
    l.push({ id: "count", label: "#" })
    userActions.forEach(a => l.push({ id: "user", label: a.label, data: a }))
    return l
  }

  // ---- Thème Omarchy ---------------------------------------------------------
  FileView {
    id: colorsFile
    path: root.home + "/.local/state/omarchy/current/theme/colors.toml"
    watchChanges: true
    onFileChanged: reload()
  }
  function color(key, fallback) {
    var m = new RegExp("^\\s*" + key + "\\s*=\\s*\"(#[0-9a-fA-F]{6,8})\"", "m").exec(colorsFile.text() || "")
    return m ? m[1] : fallback
  }
  readonly property color bg: color("background", "#1e1e2e")
  readonly property color fg: color("foreground", "#cdd6f4")
  readonly property color accent: color("accent", "#89b4fa")
  readonly property color sel: color("selection", "#45475a")
  readonly property color muted: color("muted", "#6c7086")

  // ---- Barre ------------------------------------------------------------------
  PanelWindow {
    id: panel
    visible: root.shown
    screen: root.popScreen
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "omablip"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; left: true }
    margins { left: root.popX; top: root.popY }
    implicitWidth: bar.implicitWidth
    implicitHeight: bar.implicitHeight

    Rectangle {
      id: bar
      implicitWidth: row.implicitWidth + 8
      implicitHeight: 34
      radius: 8
      color: root.bg
      border.color: root.accent
      border.width: 1

      HoverHandler { id: hover }

      Row {
        id: row
        anchors.centerIn: parent
        spacing: 0
        Repeater {
          model: root.actions
          delegate: Item {
            required property var modelData
            required property int index
            implicitWidth: label.implicitWidth + 20
            implicitHeight: 28
            Rectangle {
              anchors.fill: parent
              radius: 5
              color: ma.containsMouse ? root.sel : "transparent"
            }
            Rectangle {
              visible: index > 0
              width: 1; height: 14
              anchors.verticalCenter: parent.verticalCenter
              color: root.muted
              opacity: 0.4
            }
            Text {
              id: label
              anchors.centerIn: parent
              text: modelData.label
              color: ma.containsMouse ? root.accent : root.fg
              font.family: "JetBrainsMono Nerd Font"
              font.pixelSize: 13
            }
            MouseArea {
              id: ma
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.act(modelData.id, modelData.data)
            }
          }
        }
      }
    }
  }
}
