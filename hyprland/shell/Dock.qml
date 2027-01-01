import QtQuick
import Quickshell.Hyprland
import Quickshell.Widgets

Glass {
    id: root
    property real icon: 46
    function span(icon: real): size { return Qt.size(entries.length * (icon + 10) + 14, icon + 26); }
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

    width: span(icon).width
    height: span(icon).height
    radius: height * 0.36

    Row {
        id: row
        x: 7
        Repeater {
            model: root.entries
            delegate: MouseArea {
                id: item
                required property var modelData
                // Up to the next one and the edge: no click falls in between.
                width: root.icon + 10
                height: root.height
                hoverEnabled: true
                onClicked: {
                    const window = Hyprland.toplevels.values.find(other => Apps.forWindow(other.wayland?.appId)?.id === modelData.id);
                    if (window) window.wayland.activate();
                    else Apps.launch(modelData);
                    Session.close();
                }
                IconImage {
                    x: 5
                    width: root.icon; height: root.icon
                    source: Apps.icon(item.modelData)
                    y: item.containsMouse ? 6 : 11
                    scale: item.pressed ? 0.92 : 1
                    Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                }
                Rectangle {
                    visible: root.running.has(item.modelData.id)
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 11 + root.icon + 4
                    width: 4; height: 4; radius: 2
                    color: Theme.text
                }
            }
        }
    }
}
