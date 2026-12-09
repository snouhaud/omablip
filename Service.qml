import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// omablip : une barre d'actions au-dessus du texte sélectionné.
//
// - La sélection primaire Wayland est surveillée (wl-paste --watch) ; une fois
//   stable, la barre s'affiche près du curseur dans une surface layer-shell qui
//   ne prend jamais le focus clavier : la fenêtre d'origine garde le focus et
//   reçoit Couper/Coller.
// - Un clic long (bouton gauche tenu sans bouger ni sélectionner) ouvre une
//   barre réduite pour coller. Hyprland transmet le clic par un raccourci
//   global non bloquant, posé à l'exécution (hyprctl eval) et reposé après
//   chaque rechargement de sa config.
// - Un raccourci clavier (Super+Alt+P par défaut, posé de la même façon) ouvre
//   la barre sur la sélection, ou la barre pour coller s'il n'y en a pas ; elle
//   prend alors le focus clavier, et le rend avant d'envoyer des touches.
// - Les actions IA passent par bin/omablip-llm (modèle local Omarchy ou serveur
//   compatible OpenAI) et affichent leur résultat sous la barre.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "")).replace(/\/$/, "")
  readonly property string llmHelper: pluginDir + "/bin/omablip-llm"
  readonly property string noteHelper: pluginDir + "/bin/omablip-note"
  readonly property string home: Quickshell.env("HOME") || ""

  readonly property int maxChars: 20000
  readonly property int leaveRadius: 180
  readonly property int longPressMaxMs: 3000
  readonly property int longPressSlop: 6

  OmablipSettings { id: cfg }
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
  // Ouverte au clavier : la barre prend le focus et se pilote aux flèches.
  property bool kbMode: false
  // Action sous le curseur ou choisie au clavier (une seule à la fois).
  property int cursorIdx: -1
  property string boundKey: ""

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
  readonly property bool isMail: /^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[a-z]{2,}$/i.test(trimmed)
  readonly property bool isPath: /^(~|\/)[^\n]*$/.test(trimmed) && trimmed.length < 4096

  // ---- Sélection primaire -------------------------------------------------------
  // wl-paste --watch reports the selection already there as soon as it starts:
  // that first line is the current state, not something the user just selected,
  // so it is skipped (otherwise the bar pops up on every shell start or resume).
  property bool watcherPrimed: false

  // Les gestionnaires de mots de passe (KeePassXC, etc.) marquent ce qu'ils
  // copient du type x-kde-passwordmanagerhint : un tel contenu n'est jamais lu
  // (pas de barre sur un mot de passe sélectionné, et le collage sans format ne
  // le recopie pas sans la marque, ce qui le ferait entrer dans l'historique).
  function secretCheck(primary) {
    return "wl-paste " + (primary ? "--primary " : "") + "--list-types 2>/dev/null | grep -qi '^x-kde-passwordmanagerhint'"
  }
  readonly property string secretTest: secretCheck(true)

  Process {
    id: watcher
    running: root.active
    onRunningChanged: if (running) root.watcherPrimed = false
    command: ["wl-paste", "--primary", "--type", "text", "--watch", "sh", "-c",
      "if [ \"$CLIPBOARD_STATE\" = data ] && ! " + root.secretTest + "; then head -c " + (root.maxChars * 4) + " | base64 -w0; else cat >/dev/null; fi; echo"]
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

  // ---- Raccourcis posés dans Hyprland ------------------------------------------------
  // Raccourci posé dans Hyprland ; idempotent (retire puis remet).
  readonly property string bindLua: 'hl.unbind("mouse:272"); hl.bind("mouse:272", hl.dsp.global("omablip:click"), { non_consuming = true, description = "omablip" })'

  // Raccourci clavier réglé ; validé avant d'entrer dans du Lua.
  readonly property string shortcutKey: {
    var k = String(cfg.get("shortcut")).trim().replace(/\s+/g, " ")
    return active && /^[A-Za-z0-9_ +]{1,40}$/.test(k) ? k.toUpperCase() : ""
  }

  function syncBind() {
    var lua = longPressOn ? bindLua : 'hl.unbind("mouse:272")'
    if (boundKey !== "" && boundKey !== shortcutKey) lua += '; hl.unbind("' + boundKey + '")'
    // Toujours retirer la touche avant de la poser : deux appels lancés coup sur
    // coup peuvent s'exécuter dans le désordre et laisser un bind en double.
    if (shortcutKey !== "")
      lua += '; hl.unbind("' + shortcutKey + '"); hl.bind("' + shortcutKey + '", hl.dsp.global("omablip:show"), { description = "omablip" })'
    boundKey = shortcutKey
    Quickshell.execDetached(["hyprctl", "eval", lua])
  }
  onLongPressOnChanged: syncBind()
  onShortcutKeyChanged: if (cfg.loaded) syncBind()
  Component.onCompleted: if (cfg.loaded) syncBind()
  Connections {
    target: cfg
    function onLoadedChanged() { if (cfg.loaded) root.syncBind() }
  }

  // ---- Raccourci clavier --------------------------------------------------------------
  GlobalShortcut {
    appid: "omablip"
    name: "show"
    description: "omablip: show the bar for the selection (or paste)"
    onPressed: {
      if (root.shown) { root.hide(); return }
      if (root.active && !kbProbe.running) kbProbe.running = true
    }
  }
  Process {
    id: kbProbe
    command: ["sh", "-c",
      "if " + root.secretTest + "; then s=; else s=$(wl-paste --primary --no-newline --type text 2>/dev/null | head -c " + (root.maxChars * 4) + " | base64 -w0); fi; "
      + "printf '{\"s\":\"%s\",\"c\":%s,\"w\":%s,\"m\":%s}' \"$s\" \"$(hyprctl -j cursorpos)\" \"$(hyprctl -j activewindow)\" \"$(hyprctl -j monitors)\""]
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { return }
        var t = ""
        try { t = d.s ? Qt.atob(d.s) : "" } catch (e) { t = "" }
        try { t = decodeURIComponent(escape(t)) } catch (e) {}
        t = t.substring(0, root.maxChars)
        // Curseur hors de la fenêtre active : la barre s'ouvre au milieu de la fenêtre.
        var w = d.w && d.w.address ? d.w : null
        if (w && w.at && w.size) {
          var inside = d.c.x >= w.at[0] && d.c.x < w.at[0] + w.size[0] && d.c.y >= w.at[1] && d.c.y < w.at[1] + w.size[1]
          if (!inside) d.c = { x: w.at[0] + w.size[0] / 2, y: w.at[1] + w.size[1] / 2 }
        }
        if (t.trim() === "") root.present(d, true, true)
        else { root.pending = t; root.present(d, false, true) }
      }
    }
  }

  // ---- Clic long ------------------------------------------------------------------
  GlobalShortcut {
    appid: "omablip"
    name: "click"
    description: "omablip: left click (long press to paste, click elsewhere to close)"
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
  function present(d, paste, kb) {
    if (!active) return
    var w = d.w && d.w.address ? d.w : null
    if (w && excluded.indexOf(String(w.class)) >= 0) return
    if (!kb && !paste && pending === lastShown && Date.now() - lastHiddenAt < 1500) return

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
    kbMode = !!kb
    cursorIdx = kbMode ? 0 : -1
    pasteMode = paste
    text = paste ? "" : pending
    win = w
    mon = m
    anchorX = d.c.x; anchorY = d.c.y
    popScreen = scr
    shown = true
    place()
    if (!paste) lastShown = text
    if (!kbMode) hideTimer.restart()
    loadUserActions.running = true
    if (kbMode) Qt.callLater(() => keyCatcher.forceActiveFocus())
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
    onTriggered: if (hover.hovered || root.sticky || root.kbMode) restart(); else root.hide()
  }

  // Le curseur s'éloigne : on ferme (sauf pendant une réponse IA).
  Timer {
    interval: 200
    repeat: true
    running: root.shown && !root.sticky && !root.kbMode && !hover.hovered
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
      // Au clavier, la barre prend le focus : Hyprland annonce alors une fenêtre active vide.
      else if (ev.name === "activewindowv2" && data !== own && !(root.kbMode && data === "")) root.hide()
      else if (ev.name === "closewindow" && data === own) root.hide()
    }
  }

  // ---- Actions perso : ~/.config/omablip/actions/* ------------------------------------
  // Texte sur stdin et dans $OMABLIP_TEXT ; « .replace » dans le nom = la sortie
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
  // Lance une commande détachée. Le texte sélectionné passe par `env` (variables
  // d'environnement, lisibles par le seul utilisateur) et jamais par la ligne de
  // commande, que tout compte de la machine peut lire dans `ps`.
  Process { id: detached }
  function run(argv, env) {
    if (!env) { Quickshell.execDetached(argv); return }
    detached.command = argv
    detached.environment = env
    detached.startDetached()
  }
  function copyText(s) { run(["sh", "-c", "printf '%s' \"$OMABLIP_TEXT\" | wl-copy"], { OMABLIP_TEXT: s }) }

  function notify(title, body) {
    run(["notify-send", "-a", "omablip", title, body || ""])
  }

  // Touches envoyées à la surface qui a le focus clavier, en deux temps comme
  // le copier-coller universel d'Omarchy (Hyprland 0.57, config Lua).
  function keysLua(mods, key) {
    var k = "{ mods = \"" + mods + "\", key = \"" + key + "\", state = "
    return "hl.dispatch(hl.dsp.send_key_state(" + k + "\"down\" }))"
      + "; hl.timer(function() hl.dispatch(hl.dsp.send_key_state(" + k + "\"up\" })) end, { timeout = 50, type = \"oneshot\" })"
  }
  // Ouverte au clavier, la barre tient le focus : on la ferme, puis on laisse à
  // Hyprland le temps de rendre le focus à la fenêtre avant d'envoyer les touches.
  function keyDelay() { return kbMode ? "0.15" : "0.08" }
  function shortcut(mods, key) {
    if (kbMode) run(["sh", "-c", "sleep " + keyDelay() + " && hyprctl eval \"$1\"", "sh", keysLua(mods, key)])
    else run(["hyprctl", "eval", keysLua(mods, key)])
  }
  function pasteKeys() { return inTerminal ? "CTRL SHIFT" : "CTRL" }

  function replaceWith(s) {
    run(["sh", "-c", "printf '%s' \"$OMABLIP_TEXT\" | wl-copy && sleep " + keyDelay() + " && hyprctl eval \"$1\"",
         "sh", keysLua(pasteKeys(), "V")], { OMABLIP_TEXT: s })
  }

  function act(id, data) {
    var t = text
    var keep = id === "aipage" || id === "back" || id === "ai"
    // Fermer d'abord : au clavier, cela rend le focus à la fenêtre.
    if (!keep) hide()
    switch (id) {
    case "copy": copyText(t); break
    case "cut": shortcut("CTRL", "X"); break
    case "paste": shortcut(pasteKeys(), "V"); break
    case "pasteplain":
      run(["sh", "-c", "if " + secretCheck(false) + "; then sleep $2 && hyprctl eval \"$1\"; exit 0; fi; t=$(wl-paste -n --type 'text/plain;charset=utf-8' 2>/dev/null || wl-paste -n --type text/plain 2>/dev/null) || exit 0; printf '%s' \"$t\" | wl-copy --type text/plain && sleep $2 && hyprctl eval \"$1\"",
           "sh", keysLua(pasteKeys(), "V"), keyDelay()])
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
    case "reveal": {
      // Le gestionnaire de fichiers ouvre le dossier, l'élément sélectionné
      // (FileManager1.ShowItems) ; sinon, le dossier parent avec xdg-open.
      var p = trimmed.replace(/^~/, home)
      var uri = "file://" + encodeURI(p).replace(/#/g, "%23").replace(/\?/g, "%3F").replace(/,/g, "%2C")
      run(["sh", "-c", "[ -e \"$1\" ] || { notify-send -a omablip \"$3\" \"$1\"; exit 0; }; "
        + "dbus-send --session --print-reply --dest=org.freedesktop.FileManager1 /org/freedesktop/FileManager1 "
        + "org.freedesktop.FileManager1.ShowItems \"array:string:$2\" string: >/dev/null 2>&1 || xdg-open \"$(dirname -- \"$1\")\"",
        "sh", p, uri, strings.t("reveal.missing")])
      break
    }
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
      // Fichiers lisibles par le seul utilisateur, effacés au bout de 7 jours.
      run(["sh", "-c", "umask 077; d=\"${XDG_CACHE_HOME:-$HOME/.cache}/omablip\"; mkdir -p \"$d\" && chmod 700 \"$d\" && "
           + "find \"$d\" -maxdepth 1 -name 'selection-*.txt' -mtime +7 -delete; chmod 600 \"$d\"/selection-*.txt 2>/dev/null; "
           + "f=\"$d/selection-$(date +%Y%m%d-%H%M%S).txt\" && printf '%s' \"$OMABLIP_TEXT\" > \"$f\" && unset OMABLIP_TEXT && exec \"$1\" \"$f\"",
           "sh", String(cfg.get("editor")).trim() || "kakko"], { OMABLIP_TEXT: t })
      break
    case "obsidian": noteProc.add(t); break
    case "aipage": page = "ai"; cursorIdx = kbMode ? 1 : -1; break
    case "back": page = "main"; cursorIdx = kbMode ? 0 : -1; break
    case "ai": startAi(data); break
    case "user": {
      if (data.replace)
        run(["sh", "-c", "out=$(printf '%s' \"$OMABLIP_TEXT\" | \"$1\") && printf '%s' \"$out\" | wl-copy && sleep $3 && hyprctl eval \"$2\"",
             "sh", data.path, keysLua(pasteKeys(), "V"), keyDelay()], { OMABLIP_TEXT: t })
      else
        run(["sh", "-c", "printf '%s' \"$OMABLIP_TEXT\" | \"$1\"", "sh", data.path], { OMABLIP_TEXT: t })
      break
    }
    }
  }

  // ---- Obsidian ------------------------------------------------------------------------
  Process {
    id: noteProc
    function add(t) {
      if (running) return
      command = ["sh", root.noteHelper, String(cfg.get("obsidianVault")).trim(), String(cfg.get("obsidianNote")).trim()]
      environment = { OMABLIP_TEXT: t }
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
      cfg.get("ollamaStart") ? "1" : "0"]
    aiProc.environment = { OMABLIP_TEXT: text }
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
  // Icônes Nerd Font (jeu md-, comme la barre d'Omarchy).
  readonly property var icons: ({
    copy: "\u{F018F}", cut: "\u{F0190}", paste: "\u{F0192}", pasteplain: "\u{F0A38}",
    search: "\u{F0349}", translate: "\u{F05CA}", aipage: "\u{F0674}", open: "\u{F03CC}",
    mail: "\u{F01F0}", path: "\u{F0DCF}", reveal: "\u{F0968}", upper: "\u{F0B36}", lower: "\u{F0B35}",
    count: "\u{F0199}", editor: "\u{F0DC9}", obsidian: "\u{F0EBF}", user: "\u{F0BC3}",
    back: "\u{F004D}", "ai:translate": "\u{F05CA}", "ai:rephrase": "\u{F006A}",
    "ai:fix": "\u{F04C6}", "ai:summarize": "\u{F09A9}"
  })
  // label : légende sous les icônes ; short : mot affiché en style texte.
  function item(id, label, data, short) {
    return { id: id, label: label, short: short || label, data: data, icon: icons[id === "ai" ? "ai:" + data : id] || "\u{F0BC3}" }
  }

  readonly property var actions: {
    var l = []
    var on = id => cfg.actionOn(id)
    if (pasteMode) {
      l.push(item("paste", strings.t("action.paste")))
      if (!inTerminal) l.push(item("pasteplain", strings.t("action.pastePlain")))
      return l
    }
    if (page === "ai") {
      l.push(item("back", strings.t("ai.back"), undefined, "‹"))
      ;["translate", "rephrase", "fix", "summarize"].forEach(m => l.push(item("ai", strings.t("ai." + m), m)))
      return l
    }
    if (on("links")) {
      if (isUrl) l.push(item("open", strings.t("action.openLink"), undefined, strings.t("action.open")))
      if (isMail) l.push(item("mail", strings.t("action.mail")))
      if (isPath) {
        l.push(item("path", strings.t("action.openPath"), undefined, strings.t("action.open")))
        l.push(item("reveal", strings.t("action.reveal"), undefined, strings.t("action.revealShort")))
      }
    }
    if (on("copy")) l.push(item("copy", strings.t("action.copy")))
    if (on("cut") && !inTerminal) l.push(item("cut", strings.t("action.cut")))
    if (on("paste")) l.push(item("paste", strings.t("action.paste")))
    if (on("search")) l.push(item("search", strings.t("action.search")))
    if (on("translate")) l.push(item("translate", strings.t("action.translate")))
    if (on("ai")) l.push(item("aipage", strings.t("action.ai")))
    if (on("case") && !inTerminal) {
      l.push(item("upper", strings.t("action.upper"), undefined, "ABC"))
      l.push(item("lower", strings.t("action.lower"), undefined, "abc"))
    }
    if (on("count")) l.push(item("count", strings.t("action.count"), undefined, "#"))
    var ed = String(cfg.get("editor")).trim() || "kakko"
    if (on("editor")) l.push(item("editor", strings.t("action.editor").arg(ed), undefined, ed))
    if (on("obsidian")) l.push(item("obsidian", strings.t("action.obsidian"), undefined, "Obsidian"))
    if (on("user")) userActions.forEach(a => l.push(item("user", a.label, a)))
    return l
  }
  onActionsChanged: if (cursorIdx >= actions.length) cursorIdx = kbMode ? actions.length - 1 : -1

  // ---- Clavier ---------------------------------------------------------------------------
  // Chiffre 1–9 par la position de la touche (rangée du haut, quelle que soit
  // la disposition : en AZERTY elle donne « & é " … » sans Maj), ou par le
  // pavé numérique.
  function digit(event) {
    var sc = event.nativeScanCode - 9            // évdev + 8 : touche 1 = 10
    if (sc >= 1 && sc <= 9) return sc
    return /^[1-9]$/.test(event.text) ? Number(event.text) : 0
  }

  function onKey(event) {
    var k = Util.readingKey(event)
    if (sticky) {
      if (event.key === Qt.Key_Escape) hide()
      else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && aiResult !== "" && !inTerminal) {
        var r = aiResult; hide(); replaceWith(r)
      } else if (event.text === "c" && aiResult !== "") { copyText(aiResult); hide() }
      else return
      event.accepted = true
      return
    }
    var n = actions.length
    if (event.key === Qt.Key_Escape) { if (page === "ai") act("back"); else hide() }
    else if (k === Qt.Key_Right || event.key === Qt.Key_Tab) cursorIdx = n ? (cursorIdx + 1) % n : -1
    else if (k === Qt.Key_Left || event.key === Qt.Key_Backtab) cursorIdx = n ? (cursorIdx - 1 + n) % n : -1
    else if (event.key === Qt.Key_Home) cursorIdx = 0
    else if (event.key === Qt.Key_End) cursorIdx = n - 1
    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
      if (cursorIdx >= 0 && cursorIdx < n) act(actions[cursorIdx].id, actions[cursorIdx].data)
    } else if (digit(event) >= 1 && digit(event) <= n) {
      var a = actions[digit(event) - 1]
      act(a.id, a.data)
    } else return
    event.accepted = true
  }

  // ---- Apparence ---------------------------------------------------------------------------
  // Même habillage que les menus d'Omarchy (menu clic droit du dock) : fond et
  // cadre des popups du thème, coins de Hyprland, surlignage partagé du shell.
  readonly property color fg: Commons.Color.popups.text
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.darker(fg, 1.5)
  readonly property color urgent: Commons.Color.urgent
  readonly property real cell: Style.spacing.popupRowHeight + Style.space(4)
  // Style de la barre : « icons » (icônes et légende dessous) ou « text » (mots).
  readonly property bool textBar: cfg.get("barStyle") === "text"
  readonly property string caption: cursorIdx >= 0 && cursorIdx < actions.length ? actions[cursorIdx].label : ""
  // Rien de survolé : un extrait de la sélection, en atténué.
  readonly property string excerpt: pasteMode ? "" : strings.t("caption.excerpt").arg(trimmed.replace(/\s+/g, " ").substring(0, 80))

  component Frame: BorderSurface {
    radius: Style.cornerRadius
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)
    padding: Style.spacing.sm
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    color: root.fg
  }

  // Bouton texte de la carte IA, avec sa touche en mode clavier.
  component TextButton: CursorSurface {
    id: tb
    property string label: ""
    property string key: ""
    signal activated()
    foreground: root.fg
    accent: root.accent
    hasCursor: tbMouse.containsMouse
    implicitWidth: tbRow.implicitWidth + Style.spacing.controlPaddingX * 2
    implicitHeight: Style.spacing.popupRowHeight
    Row {
      id: tbRow
      anchors.centerIn: parent
      spacing: Style.space(6)
      PlainText { text: tb.label; color: tb.hasCursor ? root.accent : root.fg }
      PlainText { visible: root.kbMode && tb.key !== ""; text: tb.key; color: root.dim; font.pixelSize: Style.font.caption; anchors.verticalCenter: parent.verticalCenter }
    }
    MouseArea {
      id: tbMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tb.activated()
    }
  }

  PanelWindow {
    id: panel
    visible: root.shown && root.popScreen !== null
    screen: root.popScreen
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "omablip"
    WlrLayershell.keyboardFocus: root.kbMode ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; left: true }
    margins { left: root.popX; top: root.popY }
    implicitWidth: Math.max(1, content.implicitWidth)
    implicitHeight: Math.max(1, content.implicitHeight)

    Item {
      id: keyCatcher
      focus: true
      Keys.onPressed: event => root.onKey(event)
    }

    Column {
      id: content
      spacing: Style.space(6)
      onImplicitHeightChanged: root.place()
      onImplicitWidthChanged: root.place()

      HoverHandler { id: hover }

      // Bande d'icônes, et sous elle le nom de l'action survolée ou choisie.
      Frame {
        id: strip
        implicitWidth: Math.max(row.implicitWidth, root.textBar ? 0 : Style.space(200)) + contentLeftInset + contentRightInset
        implicitHeight: row.implicitHeight + captionLine.height + contentTopInset + contentBottomInset

        Row {
          id: row
          x: strip.contentLeftInset
          y: strip.contentTopInset
          Repeater {
            model: root.actions
            delegate: CursorSurface {
              id: cellItem
              required property var modelData
              required property int index
              width: root.textBar ? cellLabel.implicitWidth + Style.spacing.controlPaddingX * 2 : root.cell
              height: root.textBar ? Style.spacing.popupRowHeight : root.cell
              foreground: root.fg
              accent: root.accent
              hasCursor: root.cursorIdx === index
              PlainText {
                id: cellLabel
                anchors.centerIn: parent
                text: root.textBar ? cellItem.modelData.short : cellItem.modelData.icon
                font.pixelSize: root.textBar ? Style.font.body : Style.font.iconLarge
                color: cellItem.hasCursor ? root.accent : root.fg
              }
              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: root.cursorIdx = cellItem.index
                onExited: if (!root.kbMode && root.cursorIdx === cellItem.index) root.cursorIdx = -1
                onClicked: root.act(cellItem.modelData.id, cellItem.modelData.data)
              }
            }
          }
        }

        Item {
          id: captionLine
          x: strip.contentLeftInset + Style.space(4)
          y: row.y + row.height
          width: strip.width - strip.contentLeftInset - strip.contentRightInset - Style.space(8)
          // En mode texte, la légende ne sert qu'aux touches du mode clavier.
          visible: !root.textBar || root.kbMode
          height: visible ? Style.font.caption + Style.space(10) : 0
          PlainText {
            anchors.left: parent.left
            anchors.right: root.kbMode ? keyHint.left : parent.right
            anchors.rightMargin: root.kbMode ? Style.space(8) : 0
            anchors.verticalCenter: parent.verticalCenter
            elide: Text.ElideRight
            text: root.textBar ? "" : root.caption !== "" ? root.caption : root.excerpt
            color: root.caption !== "" ? root.fg : root.dim
            font.pixelSize: Style.font.caption
          }
          PlainText {
            id: keyHint
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            visible: root.kbMode
            text: (root.actions.length > 1 ? "1–" + Math.min(9, root.actions.length) : "1") + "  ⏎  Esc"
            color: root.dim
            font.pixelSize: Style.font.caption
          }
        }
      }

      // Réponse IA.
      Frame {
        id: card
        visible: root.sticky
        width: Math.max(strip.implicitWidth, Style.space(420))
        implicitHeight: visible ? cardCol.implicitHeight + contentTopInset + contentBottomInset : 0

        Column {
          id: cardCol
          x: card.contentLeftInset + Style.space(4)
          y: card.contentTopInset + Style.space(4)
          width: card.width - card.contentLeftInset - card.contentRightInset - Style.space(8)
          spacing: Style.space(8)

          PlainText {
            width: parent.width
            text: root.aiBusy ? strings.t("ai.working").arg(strings.t("ai." + root.aiMode))
              : root.aiError !== "" ? strings.t("ai.error") : strings.t("ai." + root.aiMode)
            color: root.aiError !== "" ? root.urgent : root.accent
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Flickable {
            width: parent.width
            height: Math.min(resultText.implicitHeight, Style.space(320))
            contentHeight: resultText.implicitHeight
            clip: true
            visible: !root.aiBusy
            PlainText {
              id: resultText
              width: parent.width
              text: root.aiError !== "" ? root.aiError : root.aiResult
              wrapMode: Text.Wrap
            }
          }

          Row {
            spacing: Style.space(4)
            TextButton {
              visible: root.aiResult !== "" && !root.inTerminal
              label: strings.t("ai.replace"); key: "⏎"
              onActivated: { var r = root.aiResult; root.hide(); root.replaceWith(r) }
            }
            TextButton {
              visible: root.aiResult !== ""
              label: strings.t("action.copy"); key: "c"
              onActivated: { root.copyText(root.aiResult); root.hide() }
            }
            TextButton {
              label: root.aiBusy ? strings.t("ai.cancel") : strings.t("ai.close"); key: "Esc"
              onActivated: root.hide()
            }
          }
        }
      }
    }
  }
}
