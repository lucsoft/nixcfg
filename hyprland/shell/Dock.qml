import QtQuick
import Quickshell.Hyprland
import Quickshell.Widgets

Rectangle {
    id: root
    readonly property int icon: 46
    // Favourites first, then whatever else is running.
    readonly property var running: {
        const seen = new Map();
        for (const window of Hyprland.toplevels.values) {
            const entry = Apps.forWindow(window.wayland?.appId);
            if (entry && !seen.has(entry.id)) seen.set(entry.id, entry);
        }
        return seen;
    }
    readonly property var entries: [...Apps.favourites,
        ...[...running.values()].filter(entry => !Apps.favourites.some(other => other.id === entry.id))]

    width: row.width + 24
    height: icon + 26
    radius: 26
    color: Theme.glass

    Row {
        id: row
        x: 12; y: 11
        spacing: 10
        Repeater {
            model: root.entries
            delegate: MouseArea {
                id: item
                required property var modelData
                width: root.icon
                height: root.icon
                hoverEnabled: true
                onClicked: {
                    const window = Hyprland.toplevels.values.find(other => Apps.forWindow(other.wayland?.appId)?.id === modelData.id);
                    if (window) window.wayland.activate();
                    else Apps.launch(modelData);
                    Session.close();
                }
                IconImage {
                    width: root.icon; height: root.icon
                    source: Apps.icon(item.modelData)
                    y: item.containsMouse ? -5 : 0
                    scale: item.pressed ? 0.92 : 1
                    Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                }
                Rectangle {
                    visible: root.running.has(item.modelData.id)
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.bottom; topMargin: 4 }
                    width: 4; height: 4; radius: 2
                    color: Theme.text
                }
            }
        }
    }
}
