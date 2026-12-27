import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking
import Quickshell.Services.SystemTray
import Quickshell.Widgets

// Tray, network and volume on the right of the menu bar.
RowLayout {
    id: root
    required property var window

    spacing: 14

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
        onWheel: event => Audio.step(Math.sign(event.angleDelta.y) * 0.05)
        Symbol { name: Audio.icon }
    }
}
