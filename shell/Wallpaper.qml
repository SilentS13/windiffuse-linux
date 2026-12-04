import QtQuick
import Quickshell
import Quickshell.Wayland

// One background surface per monitor: the static backdrop (color and/or image)
// with the diffuse fluid layer drawn on top. Both live in the same PanelWindow
// so the stacking order is deterministic.
PanelWindow {
  id: root
  required property var controller

  anchors { top: true; bottom: true; left: true; right: true }
  color: root.controller.backgroundColor
  WlrLayershell.namespace: "diffuse"
  WlrLayershell.layer: WlrLayer.Background
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  mask: Region {}

  // Everything under the lyrics, sampled by the overlay for contrast.
  Item {
    id: backdropItem
    anchors.fill: parent

    Image {
      anchors.fill: parent
      source: root.controller.background
      sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
    }

    Layer {
      anchors.fill: parent
      controller: root.controller
    }
  }

  LyricsOverlay {
    anchors.fill: parent
    controller: root.controller
    backdrop: backdropItem
  }
}
