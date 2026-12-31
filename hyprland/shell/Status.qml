import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Networking

// Network, volume and notifications on the right of the menu bar.
RowLayout {
    id: root
    spacing: 14

    Symbol {
        readonly property var up: Networking.devices.values.filter(device => device.connected)
        name: up.some(device => device.type === DeviceType.Wired) ? "network-wired-symbolic"
            : up.length ? "network-wireless-signal-excellent-symbolic" : "network-offline-symbolic"
    }
    Symbol { name: Audio.icon }
    Symbol {
        visible: Notices.quiet || Notices.unseen
        name: Notices.quiet ? "notifications-disabled-symbolic" : "preferences-system-notifications-symbolic"
    }
}
