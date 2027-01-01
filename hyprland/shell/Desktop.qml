import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The greeter's clock, in the greeter's place, on an empty workspace. With
// windows the menu bar has the time.
PanelWindow {
    id: root
    required property var modelData

    screen: modelData
    WlrLayershell.namespace: "glass-clock"
    WlrLayershell.layer: WlrLayer.Bottom
    exclusionMode: ExclusionMode.Ignore
    anchors { bottom: true; left: true }
    implicitWidth: 760
    implicitHeight: 300
    color: "transparent"
    mask: Region {}
    readonly property bool shown: Boxes.on(Hyprland.monitorFor(modelData)).length === 0 && Session.mode !== "launchpad"
    visible: face.opacity > 0

    Item {
        id: face
        anchors.fill: parent
        opacity: root.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Text {
            x: 72
            anchors { bottom: date.top; bottomMargin: 6 }
            text: Qt.locale().toString(clock.date, "HH:mm")
            color: Qt.rgba(1, 1, 1, 0.08)
            font { family: Theme.font; pixelSize: 172; weight: Font.Medium; letterSpacing: -8 }
        }
        Label {
            id: date
            x: 84
            anchors { bottom: parent.bottom; bottomMargin: 72 }
            text: Qt.locale().toString(clock.date, Theme.tr("dddd, MMMM d", "dddd, d. MMMM"))
            color: Theme.bare
            font.pixelSize: 19
        }
    }
    SystemClock { id: clock; precision: SystemClock.Minutes }
}
