import QtQuick
import Quickshell.Hyprland
import Quickshell.Widgets

Glass {
    id: root
    // 1 is the overview's size.
    property real zoom: 1
    function span(zoom: real): size { return Qt.size((entries.length * 56 + 14) * zoom, 72 * zoom); }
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

    width: span(zoom).width
    height: span(zoom).height
    radius: height * 0.36

    Row {
        id: row
        // Scaled, not laid out anew: an icon loads again for every size.
        transformOrigin: Item.TopLeft
        scale: root.zoom
        x: 7 * root.zoom
        Repeater {
            model: root.entries
            delegate: MouseArea {
                id: item
                required property var modelData
                // Up to the next one and the edge: no click falls in between.
                width: 56
                height: 72
                hoverEnabled: true
                onClicked: {
                    const window = Hyprland.toplevels.values.find(other => Apps.forWindow(other.wayland?.appId)?.id === modelData.id);
                    if (window) window.wayland.activate();
                    else Apps.launch(modelData);
                    Session.close();
                }
                IconImage {
                    x: 5
                    width: 46; height: 46
                    mipmap: true
                    source: Apps.icon(item.modelData)
                    y: item.containsMouse ? 6 : 11
                    scale: item.pressed ? 0.92 : 1
                    Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                }
                Rectangle {
                    visible: root.running.has(item.modelData.id)
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 61
                    width: 4; height: 4; radius: 2
                    color: Theme.text
                }
            }
        }
    }
}
