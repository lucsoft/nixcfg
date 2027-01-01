import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The dock at the bottom of the screen: in the overview, and, a little smaller,
// wherever no window needs its place.
PanelWindow {
    id: root
    required property var modelData
    readonly property var monitor: Hyprland.monitorFor(modelData)
    readonly property bool overview: Session.mode === "overview" && monitor === Session.monitor
    readonly property bool shown: Session.mode ? overview : room.free
    readonly property size small: dock.span(desktop)
    readonly property real desktop: 0.78
    // 1 in the overview, in step with its windows
    property real grown: overview && Session.ready ? 1 : 0
    Behavior on grown { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

    Room {
        id: room
        monitor: root.monitor
        areas: [Qt.rect((root.modelData.width - root.small.width) / 2, root.modelData.height - 14 - root.small.height, root.small.width, root.small.height)]
    }

    screen: modelData
    WlrLayershell.namespace: "glass-dock"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { bottom: true; left: true; right: true }
    implicitHeight: 112
    color: "transparent"
    visible: shown || slide.y < implicitHeight
    mask: Region { x: dock.x; y: dock.y; width: root.shown ? dock.width : 0; height: dock.height }

    Dock {
        id: dock
        zoom: root.desktop + (1 - root.desktop) * root.grown
        anchors { bottom: parent.bottom; bottomMargin: 14 + 12 * root.grown; horizontalCenter: parent.horizontalCenter }
        transform: Translate {
            id: slide
            y: root.shown ? 0 : root.implicitHeight
            Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        }
    }
}
