import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The menu bar. Only where no window needs its place, with an overlay open or
// with the pointer in the upper right corner, so a window gets the whole screen.
PanelWindow {
    id: root
    required property var modelData
    readonly property var monitor: Hyprland.monitorFor(modelData)
    readonly property var workspace: monitor?.activeWorkspace
    readonly property bool empty: (workspace?.toplevels.values.length ?? 0) === 0
    // These hide the desktop and its big clock.
    readonly property bool covered: ["overview", "launchpad"].includes(Session.mode)
    readonly property bool overlay: covered || Session.panel !== ""
    readonly property bool peeking: Session.peeking === modelData
    readonly property bool shown: room.free || peeking || (overlay && monitor === Session.monitor)

    Room {
        id: room
        monitor: root.monitor
        areas: [left, tray, right].filter(part => part.width > 0).map(part => Qt.rect(part.x, part.y, part.width, part.height))
    }

    screen: modelData
    WlrLayershell.namespace: "glass-bar"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; left: true; right: true }
    implicitHeight: 64
    color: "transparent"
    visible: shown || strip.y > -implicitHeight
    // Not `item: left`: that misses the strip sliding in, and stays off screen.
    // Called out by the pointer, it is one strip: on the way to an icon the
    // pointer must not leave it.
    mask: Region {
        width: root.peeking && !Session.mode && !Session.panel ? root.width : 0
        height: root.implicitHeight
        regions: [
            Region { x: left.x; y: left.y; width: left.width; height: left.height },
            Region { x: tray.x; y: tray.y; width: tray.width; height: tray.height },
            Region { x: right.x; y: right.y; width: right.width; height: right.height }
        ]
    }

    HoverHandler { onHoveredChanged: Session.peek(root.modelData, hovered && root.peeking) }

    Item {
        id: strip
        width: parent.width
        height: parent.height
        y: root.shown ? 0 : -root.implicitHeight
        Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }

        Glass {
            id: left
            x: 14; y: 12
            width: leftRow.implicitWidth + 28
            height: 38
            radius: height / 2

            RowLayout {
                id: leftRow
                anchors.centerIn: parent
                spacing: 16
                MouseArea {
                    implicitWidth: 19; implicitHeight: 19
                    onClicked: Session.toggle("launchpad")
                    Symbol { anchors.fill: parent; source: Qt.resolvedUrl("nix-snowflake.png") }
                }
                Row {
                    spacing: 7
                    Repeater {
                        model: Hyprland.workspaces.values.filter(space => space.id > 0 && space.monitor === root.monitor)
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool current: modelData === root.workspace
                            width: current ? 22 : 7
                            height: 7
                            radius: 3.5
                            color: current ? Theme.text : Qt.alpha(Theme.text, 0.42)
                            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            MouseArea { anchors.fill: parent; anchors.margins: -5; onClicked: parent.modelData.activate() }
                        }
                    }
                }
            }
        }

        Glass {
            id: tray
            visible: programs.width > 0
            anchors { right: right.left; rightMargin: 8 }
            y: 12
            width: programs.width > 0 ? programs.width + 12 : 0
            height: 38
            radius: height / 2
            Tray { id: programs; anchors.centerIn: parent }
        }

        Glass {
            id: right
            anchors { right: parent.right; rightMargin: 14 }
            y: 12
            width: status.width + 6
            height: 38
            radius: height / 2
            Status {
                id: status
                anchors.centerIn: parent
                time: !root.empty || root.covered ? Qt.locale().toString(clock.date, Theme.tr("ddd MMM d  h:mm", "ddd d. MMM  HH:mm")) : ""
            }
        }
    }
    SystemClock { id: clock; precision: SystemClock.Minutes }
}
