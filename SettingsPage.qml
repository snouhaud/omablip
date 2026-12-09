import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Réglages d'omablip, dans la carte du widget. Chaque changement est écrit
// aussitôt dans ~/.config/omablip/settings.json, que le service relit.
Item {
  id: page
  required property var cfg
  required property var strings

  readonly property color foreground: Commons.Color.popups.text
  readonly property color dim: Qt.darker(foreground, 1.4)
  readonly property string fontFamily: Style.font.family

  implicitHeight: column.implicitHeight

  readonly property string provider: cfg.get("aiProvider")

  // Modèles Ollama : [{ name, cloud }], relus à l'ouverture et quand l'hôte
  // ou le fournisseur change.
  property var ollamaModels: []
  readonly property var ollamaOptions: {
    var l = [{ value: "", label: strings.t("settings.ollamaFirstLocal") }]
    var cur = String(cfg.get("aiModel"))
    var seen = false
    ollamaModels.forEach(m => {
      if (m.name === cur) seen = true
      l.push({ value: m.name, label: m.cloud ? strings.t("settings.ollamaCloud").arg(m.name) : m.name })
    })
    if (cur !== "" && !seen) l.push({ value: cur, label: cur })
    return l
  }
  // Adresse en http:// vers une autre machine : la sélection (et la clé d'API)
  // y circule en clair.
  function insecure(url) {
    var u = String(url || "").trim().toLowerCase()
    return /^http:\/\//.test(u) && !/^http:\/\/(localhost|127\.[0-9.]+|\[::1\])(:[0-9]+)?(\/|$)/.test(u)
  }
  function refreshOllama() {
    if (provider !== "ollama" || ollamaList.running) return
    ollamaList.command = ["sh", decodeURIComponent(String(Qt.resolvedUrl("bin/omablip-llm")).replace(/^file:\/\//, "")),
      "--list-ollama", String(cfg.get("ollamaHost")).trim() || "http://127.0.0.1:11434"]
    ollamaList.running = true
  }
  onProviderChanged: refreshOllama()
  onVisibleChanged: if (visible) refreshOllama()
  Component.onCompleted: refreshOllama()
  Connections {
    target: page.cfg
    function onValuesChanged() { if (page.provider === "ollama") ollamaRefresh.restart() }
  }
  Timer { id: ollamaRefresh; interval: 300; onTriggered: page.refreshOllama() }

  Process {
    id: ollamaList
    stdout: StdioCollector {
      onStreamFinished: {
        var out = []
        text.split("\n").forEach(line => {
          var p = line.split("\t")
          if (p[0] && /^[A-Za-z0-9._:\/-]{1,200}$/.test(p[0])) out.push({ name: p[0], cloud: p[1] === "cloud" })
        })
        page.ollamaModels = out
      }
    }
  }

  readonly property var languageOptions: ["fr", "en", "de", "es", "it", "pt", "nl", "da", "sv", "pl", "ru", "ja", "zh", "ko", "ar"]
    .map(c => ({ value: c, label: strings.t("lang." + c) }))
  readonly property var engineOptions: [
    { value: "duckduckgo", label: "DuckDuckGo" }, { value: "google", label: "Google" },
    { value: "kagi", label: "Kagi" }, { value: "startpage", label: "Startpage" },
    { value: "qwant", label: "Qwant" }, { value: "ecosia", label: "Ecosia" }]

  component Hint: Text {
    width: parent ? parent.width : 0
    textFormat: Text.PlainText
    color: page.dim
    font.family: page.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: page.foreground
    font.family: page.fontFamily
    font.pixelSize: Style.font.body
  }

  // Champ texte enregistré quand on quitte le champ ou valide.
  component SettingField: Column {
    id: sf
    property string key: ""
    property string label: ""
    property string placeholder: ""
    width: parent ? parent.width : 0
    spacing: Style.space(4)
    Label { text: sf.label; visible: sf.label !== "" }
    TextField {
      id: tf
      width: parent.width
      foreground: page.foreground
      placeholderText: sf.placeholder
      text: String(page.cfg.get(sf.key))
      onEditingFinished: if (text !== String(page.cfg.get(sf.key))) page.cfg.set(sf.key, text.trim())
    }
  }

  component SettingNumber: NumberField {
    property string key: ""
    width: parent ? parent.width : 0
    foreground: page.foreground
    fontFamily: page.fontFamily
    value: page.cfg.num(key, from, to)
    onModified: function(v) { page.cfg.set(key, v) }
  }

  Column {
    id: column
    width: page.width
    spacing: Style.space(10)

    Row {
      width: parent.width
      spacing: Style.space(8)
      Text {
        textFormat: Text.PlainText
        width: parent.width - toggle.width - parent.spacing
        anchors.verticalCenter: parent.verticalCenter
        text: "omablip"
        color: page.foreground
        font.family: page.fontFamily
        font.pixelSize: Style.font.heading
        font.bold: true
      }
      ToggleSwitch {
        id: toggle
        checked: page.cfg.get("enabled")
        foreground: page.foreground
        onToggled: page.cfg.set("enabled", !page.cfg.get("enabled"))
      }
    }
    Hint { text: page.strings.t("settings.intro") }

    Toggle {
      width: parent.width
      label: page.strings.t("settings.longPress")
      description: page.strings.t("settings.longPressHint")
      checked: page.cfg.get("longPress")
      foreground: page.foreground
      fontFamily: page.fontFamily
      onClicked: page.cfg.set("longPress", !page.cfg.get("longPress"))
    }

    // ------------------------------------------------------------ actions
    PanelSectionHeader { text: page.strings.t("settings.actions"); foreground: page.foreground; fontFamily: page.fontFamily }

    Repeater {
      model: page.cfg.actionIds
      delegate: Toggle {
        required property string modelData
        width: column.width
        label: page.strings.t("settings.action." + modelData)
        description: page.strings.t("settings.action." + modelData + ".hint")
        checked: page.cfg.actionOn(modelData)
        foreground: page.foreground
        fontFamily: page.fontFamily
        onClicked: page.cfg.setAction(modelData, !page.cfg.actionOn(modelData))
      }
    }

    Button {
      text: page.strings.t("settings.openActions")
      foreground: page.foreground
      bordered: true
      onClicked: Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && xdg-open \"$1\"", "sh", page.cfg.actionsDir])
    }
    Hint { text: page.strings.t("settings.userActionsHint") }

    // ------------------------------------------------------------ search & translation
    PanelSectionHeader { text: page.strings.t("settings.searchTranslate"); foreground: page.foreground; fontFamily: page.fontFamily }

    Dropdown {
      width: parent.width
      label: page.strings.t("settings.searchEngine")
      options: page.engineOptions
      value: page.cfg.get("searchEngine")
      onChanged: function(v) { page.cfg.set("searchEngine", v) }
    }
    Dropdown {
      width: parent.width
      label: page.strings.t("settings.translateTo")
      options: page.languageOptions
      value: page.cfg.get("translateTo")
      onChanged: function(v) { page.cfg.set("translateTo", v) }
    }
    Dropdown {
      width: parent.width
      label: page.strings.t("settings.translateAlt")
      options: page.languageOptions
      value: page.cfg.get("translateAlt")
      onChanged: function(v) { page.cfg.set("translateAlt", v) }
    }

    // ------------------------------------------------------------ AI
    PanelSectionHeader { text: page.strings.t("settings.ai"); foreground: page.foreground; fontFamily: page.fontFamily }

    Dropdown {
      width: parent.width
      label: page.strings.t("settings.aiProvider")
      options: ["auto", "omarchy", "ollama", "custom"].map(v => ({ value: v, label: page.strings.t("settings.provider." + v) }))
      value: page.cfg.get("aiProvider")
      onChanged: function(v) {
        if (v === page.cfg.get("aiProvider")) return
        page.cfg.set("aiProvider", v)
        page.cfg.set("aiModel", "")
      }
    }
    Hint { text: page.strings.t("settings.provider." + page.provider + ".hint") }

    // Ollama : hôte, modèle choisi dans la liste, démarrage automatique.
    SettingField {
      visible: page.provider === "ollama"
      key: "ollamaHost"; label: page.strings.t("settings.ollamaHost"); placeholder: "http://127.0.0.1:11434"
    }
    Hint {
      visible: page.provider === "ollama" && page.insecure(page.cfg.get("ollamaHost"))
      text: page.strings.t("settings.insecure")
      color: Commons.Color.urgent
    }
    Dropdown {
      visible: page.provider === "ollama"
      width: parent.width
      label: page.strings.t("settings.aiModel")
      options: page.ollamaOptions
      value: page.cfg.get("aiModel")
      onChanged: function(v) { page.cfg.set("aiModel", v) }
    }
    Hint {
      visible: page.provider === "ollama"
      text: page.ollamaModels.length === 0 ? page.strings.t("settings.ollamaNoModel")
        : page.strings.t("settings.ollamaCloudHint")
    }
    Toggle {
      visible: page.provider === "ollama"
      width: parent.width
      label: page.strings.t("settings.ollamaStart")
      description: page.strings.t("settings.ollamaStartHint")
      checked: page.cfg.get("ollamaStart")
      foreground: page.foreground
      fontFamily: page.fontFamily
      onClicked: page.cfg.set("ollamaStart", !page.cfg.get("ollamaStart"))
    }

    // Serveur compatible OpenAI.
    SettingField {
      visible: page.provider === "custom"
      key: "aiEndpoint"; label: page.strings.t("settings.aiEndpoint"); placeholder: "http://127.0.0.1:8080/v1"
    }
    Hint {
      visible: page.provider === "custom" && page.insecure(page.cfg.get("aiEndpoint"))
      text: page.strings.t("settings.insecure")
      color: Commons.Color.urgent
    }
    SettingField {
      visible: page.provider === "custom" || page.provider === "omarchy"
      key: "aiModel"; label: page.strings.t("settings.aiModel"); placeholder: page.strings.t("settings.aiModelAuto")
    }
    SettingField {
      visible: page.provider === "custom"
      key: "aiKeyEnv"; label: page.strings.t("settings.aiKeyEnv"); placeholder: "OPENAI_API_KEY"
    }

    // ------------------------------------------------------------ editor & Obsidian
    PanelSectionHeader { text: page.strings.t("settings.destinations"); foreground: page.foreground; fontFamily: page.fontFamily }
    SettingField { key: "editor"; label: page.strings.t("settings.editor"); placeholder: "kakko" }
    SettingField { key: "obsidianVault"; label: page.strings.t("settings.obsidianVault"); placeholder: page.strings.t("settings.obsidianVaultAuto") }
    SettingField { key: "obsidianNote"; label: page.strings.t("settings.obsidianNote"); placeholder: "Inbox.md" }

    // ------------------------------------------------------------ timing & privacy
    PanelSectionHeader { text: page.strings.t("settings.behavior"); foreground: page.foreground; fontFamily: page.fontFamily }
    Dropdown {
      width: parent.width
      label: page.strings.t("settings.barStyle")
      options: [{ value: "icons", label: page.strings.t("settings.barStyle.icons") }, { value: "text", label: page.strings.t("settings.barStyle.text") }]
      value: page.cfg.get("barStyle")
      onChanged: function(v) { page.cfg.set("barStyle", v) }
    }
    SettingField { key: "shortcut"; label: page.strings.t("settings.shortcut"); placeholder: "SUPER + ALT + P" }
    Hint { text: page.strings.t("settings.shortcutHint") }
    SettingNumber { key: "settleMs"; label: page.strings.t("settings.settleMs"); from: 100; to: 2000; stepSize: 50 }
    SettingNumber { key: "longPressMs"; label: page.strings.t("settings.longPressMs"); from: 250; to: 2000; stepSize: 50 }
    SettingNumber { key: "hideAfterMs"; label: page.strings.t("settings.hideAfterMs"); from: 1500; to: 60000; stepSize: 500 }
    SettingField { key: "excluded"; label: page.strings.t("settings.excluded") }
    Hint { text: page.strings.t("settings.excludedHint") }
  }
}
