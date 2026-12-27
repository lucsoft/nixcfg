import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// A full-screen pane under the overlays. hyprglass draws it with `xray`, so it
// shows the running wallpaper, softened, and hides the windows.
PanelWindow {
    required property var modelData
    readonly property bool shown: (Session.mode === "overview" || Session.mode === "launchpad")
        && Hyprland.monitorFor(modelData) === Session.monitor

    screen: modelData
    WlrLayershell.namespace: "glass-backdrop"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: Qt.rgba(0.03, 0.03, 0.03, 0.24)
    visible: shown
    MouseArea { anchors.fill: parent; onClicked: Session.close() }
}
