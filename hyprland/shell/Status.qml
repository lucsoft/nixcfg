import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Widgets

// Tray, network and volume on the right of the menu bar.
RowLayout {
    id: root
    required property var window
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property real volume: sink?.audio?.muted ? 0 : (sink?.audio?.volume ?? 0)

    spacing: 14
    PwObjectTracker { objects: [root.sink] }

    Repeater {
        model: SystemTray.items
        delegate: MouseArea {
            id: item
            required property var modelData
            implicitWidth: 16
            implicitHeight: 16
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: event => {
                if (event.button === Qt.LeftButton && !modelData.onlyMenu) {
                    modelData.activate();
                } else if (modelData.hasMenu) {
                    const at = item.mapToItem(null, 0, item.height + 12);
                    modelData.display(root.window, at.x, at.y);
                }
            }
            IconImage { anchors.fill: parent; source: item.modelData.icon }
        }
    }
    Symbol {
        readonly property var up: Networking.devices.values.filter(device => device.connected)
        name: up.some(device => device.type === DeviceType.Wired) ? "network-wired-symbolic"
            : up.length ? "network-wireless-signal-excellent-symbolic" : "network-offline-symbolic"
    }
    MouseArea {
        implicitWidth: 16
        implicitHeight: 16
        onClicked: Session.run(["gnome-control-center", "sound"])
        onWheel: event => {
            if (root.sink?.audio)
                root.sink.audio.volume = Math.max(0, Math.min(1, root.sink.audio.volume + Math.sign(event.angleDelta.y) * 0.05));
        }
        Symbol {
            name: root.volume === 0 ? "audio-volume-muted-symbolic" : root.volume < 0.34 ? "audio-volume-low-symbolic"
                : root.volume < 0.67 ? "audio-volume-medium-symbolic" : "audio-volume-high-symbolic"
        }
    }
}
