import QtQuick
import Quickshell

ShellRoot {
  Variants {
    model: Quickshell.screens
    delegate: Scope {
      required property var modelData
      Wallpaper {
        screen: modelData
        controller: Controller
      }
    }
  }
}
