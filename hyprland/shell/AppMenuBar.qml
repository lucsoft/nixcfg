import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The menus of the focused window as one piece of glass on its top edge, next
// to the title. Small at first, like the window buttons; it grows in use.
PanelWindow {
    id: root
    required property var modelData
    readonly property var monitor: Hyprland.monitorFor(modelData)
    readonly property var window: AppMenu.window
    readonly property bool here: !!window && window.monitor === monitor
    readonly property bool shown: AppMenu.shown && here

    readonly property var box: {
        const info = window?.lastIpcObject;
        if (!info?.at || !monitor) return Qt.rect(0, 0, 0, 0);
        const [x, y, width, height] = Boxes.moved[window.address] || [...info.at, ...info.size];
        return Qt.rect(x - monitor.x, y - monitor.y, width, height);
    }
    readonly property real title: window?.lastIpcObject?.fullscreen === 2 ? 0 : AppMenu.titles[window?.address] ?? 0

    property real progress: shown ? 1 : 0
    Behavior on progress { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

    screen: modelData
    WlrLayershell.namespace: "glass-menu"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    visible: shown || progress > 0
    mask: Region { x: group.x - 10; y: group.y; width: root.shown ? group.width + 10 : 0; height: group.height }

    Glass {
        id: group
        property real grow: AppMenu.open || pointer.hovered ? 1 : 0
        Behavior on grow { SpringAnimation { spring: 5; damping: 0.34; epsilon: 0.002 } }

        // Next to the title, or over it where that leaves no room.
        readonly property real beside: root.box.x + 16 + (root.title ? root.title + 8 : 0)
        readonly property real start: beside + width > root.box.x + root.box.width - 130 ? root.box.x + 16 : beside
        x: Math.max(8, Math.min(root.width - width - 8, start)) - 12 * (1 - root.progress)
        // The same line as the window buttons, and never off the screen.
        y: Math.max(2, (root.window?.lastIpcObject?.floating ? 0 : root.box.y - 9), root.box.y - height / 2)
        width: row.width + 6 + 2 * grow
        height: 22 + 14 * grow
        radius: height / 2
        opacity: root.progress

        HoverHandler { id: pointer; onHoveredChanged: if (root.here) AppMenu.inside = hovered }

        Rectangle {
            readonly property var item: items.count > 0 ? items.itemAt(spot) : null
            property int spot: 0
            readonly property int wanted: AppMenu.open ? AppMenu.index : row.under
            onWantedChanged: if (wanted >= 0) spot = wanted
            x: row.x + (item?.x ?? 0)
            anchors.verticalCenter: parent.verticalCenter
            width: item?.width ?? 0
            height: parent.height - 8
            radius: height / 2
            color: Theme.hover
            opacity: wanted >= 0 ? 1 : 0
            Behavior on x { enabled: AppMenu.open || row.under >= 0; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on width { enabled: AppMenu.open || row.under >= 0; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: 120 } }
        }

        Row {
            id: row
            property int under: -1
            anchors.centerIn: parent
            Repeater {
                id: items
                model: AppMenu.menus
                delegate: MouseArea {
                    id: entry
                    required property var modelData
                    required property int index
                    readonly property bool current: AppMenu.open && AppMenu.index === index
                    width: label.implicitWidth + 18 + 6 * group.grow
                    height: group.height
                    hoverEnabled: true
                    onEntered: { row.under = index; if (AppMenu.dropped) AppMenu.show(index, true); }
                    onExited: if (row.under === index) row.under = -1
                    onPressed: current && AppMenu.dropped ? Session.closePanel() : AppMenu.show(index, true)
                    Label {
                        id: label
                        anchors.centerIn: parent
                        text: entry.modelData.text
                        textFormat: Text.PlainText
                        font.pixelSize: 11 + 2 * group.grow
                        font.weight: Font.DemiBold
                        opacity: entry.modelData.enabled ? 1 : 0.4
                    }
                    Binding { target: AppMenu; property: "cardX"; when: entry.current && root.here; value: group.x + row.x + entry.x }
                }
            }
        }
    }
    Binding { target: AppMenu; property: "cardY"; when: root.here; value: group.y + group.height + 8 }
}
