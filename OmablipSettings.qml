import QtQuick
import Quickshell
import Quickshell.Io

// Réglages d'omablip, partagés par le service et le widget de la barre :
// ~/.config/omablip/settings.json, relu dès qu'il change (y compris à la main).
// Le fichier ne contient que ce qui diffère des valeurs par défaut.
Item {
  id: root

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")) + "/omablip"
  readonly property string actionsDir: configDir + "/actions"
  readonly property string path: configDir + "/settings.json"

  // Ordre d'affichage des actions dans la barre, et leur état par défaut.
  readonly property var actionIds: ["links", "copy", "cut", "paste", "search", "translate",
    "ai", "case", "count", "editor", "obsidian", "user"]
  readonly property var actionDefaults: ({
    links: true, copy: true, cut: true, paste: true, search: true, translate: true,
    ai: true, "case": false, count: false, editor: true, obsidian: true, user: true
  })

  readonly property var defaults: ({
    enabled: true,
    longPress: true,
    settleMs: 350,
    longPressMs: 500,
    shortcut: "SUPER + ALT + P",
    barStyle: "icons",
    hideAfterMs: 5000,
    searchEngine: "duckduckgo",
    translateTo: "fr",
    translateAlt: "en",
    excluded: "org.keepassxc.KeePassXC, KeePassXC, 1Password, Bitwarden, com.bitwarden.desktop",
    aiProvider: "auto",
    ollamaHost: "http://127.0.0.1:11434",
    ollamaStart: true,
    aiEndpoint: "",
    aiModel: "",
    aiKeyEnv: "",
    editor: "kakko",
    obsidianVault: "",
    obsidianNote: "Inbox.md"
  })

  property var values: ({})
  property bool loaded: false

  function get(key) {
    var v = values[key]
    var d = defaults[key]
    if (v === undefined || v === null || typeof v !== typeof d) return d
    if (typeof d === "string") return String(v).substring(0, 2000)
    return v
  }

  function num(key, min, max) {
    var v = Number(get(key))
    if (!isFinite(v)) v = defaults[key]
    return Math.max(min, Math.min(max, Math.round(v)))
  }

  function actionOn(id) {
    var a = values.actions
    if (a && typeof a === "object" && typeof a[id] === "boolean") return a[id]
    return actionDefaults[id] === true
  }

  function set(key, value) {
    var next = clone(values)
    if (value === defaults[key]) delete next[key]
    else next[key] = value
    commit(next)
  }

  function setAction(id, on) {
    var next = clone(values)
    var a = next.actions && typeof next.actions === "object" ? next.actions : {}
    if (on === actionDefaults[id]) delete a[id]
    else a[id] = on
    if (Object.keys(a).length) next.actions = a
    else delete next.actions
    commit(next)
  }

  function clone(o) {
    try { return JSON.parse(JSON.stringify(o || {})) } catch (e) { return {} }
  }

  function commit(next) {
    values = next
    mkdir.running = true
  }

  function parse() {
    var data = {}
    try { data = JSON.parse(file.text() || "{}") } catch (e) { data = {} }
    values = data && typeof data === "object" && !Array.isArray(data) ? data : {}
    loaded = true
  }

  Process {
    id: mkdir
    command: ["mkdir", "-p", root.configDir]
    onExited: file.setText(JSON.stringify(root.values, null, 2) + "\n")
  }

  FileView {
    id: file
    path: root.path
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parse()
    onLoadFailed: { root.values = ({}); root.loaded = true }
  }
}
