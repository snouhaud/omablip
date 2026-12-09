import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bouton omablip dans la barre : clic gauche = réglages, clic droit ou milieu =
// mettre en pause / reprendre.
BarWidget {
  id: root
  moduleName: "io.github.snouhaud.omablip"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  function close() { popupOpen = false }

  OmablipSettings { id: cfg }
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property bool enabledNow: cfg.get("enabled")

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0BD7}"
    dimmed: !root.enabledNow
    tooltipText: root.enabledNow ? strings.t("widget.tooltipOn") : strings.t("widget.tooltipOff")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.popupOpen = !root.popupOpen
      else cfg.set("enabled", !root.enabledNow)
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(360))
    contentHeight: popup.cappedContentHeight(settingsPage.implicitHeight)

    Flickable {
      anchors.fill: parent
      contentHeight: settingsPage.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds

      SettingsPage {
        id: settingsPage
        width: parent.width
        cfg: cfg
        strings: strings
      }
    }
  }
}
