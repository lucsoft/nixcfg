pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking

// The network and Bluetooth hardware, as the bar and the control center show it.
Singleton {
    readonly property var wifi: Networking.devices.values.find(device => device.type === DeviceType.Wifi) ?? null
    readonly property var wired: Networking.devices.values.find(device => device.type === DeviceType.Wired && device.connected) ?? null
    readonly property var network: wifi?.networks.values.find(network => network.connected) ?? null
    readonly property var bluetooth: Bluetooth.defaultAdapter
    readonly property var paired: bluetooth?.devices.values.filter(device => device.paired) ?? []

    function strength(network: var): string {
        const signal = network?.signalStrength ?? 1;
        return `network-wireless-signal-${signal > 0.75 ? "excellent" : signal > 0.5 ? "good" : signal > 0.25 ? "ok" : "weak"}-symbolic`;
    }
}
