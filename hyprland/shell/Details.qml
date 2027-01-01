import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Pipewire

// One subject on one pane of glass: under its icon in the menu bar, or, with a
// way `back`, in place of the control center.
Glass {
    id: root
    // "wifi", "bluetooth", "sound" or "power"
    required property string kind
    property bool nested: false
    signal back

    function leave(run: var): void { Session.close(); run(); }
    readonly property bool wifi: kind === "wifi"
    readonly property bool bluetooth: kind === "bluetooth"
    readonly property bool radio: wifi || bluetooth
    readonly property bool present: wifi ? Devices.wifi !== null : Devices.bluetooth !== null
    readonly property bool on: present && (wifi ? Networking.wifiEnabled : Devices.bluetooth.enabled)

    height: content.height + 16
    radius: 28
    color: Theme.card
    clip: true
    // Networks turn up one by one.
    property bool settled: false
    Timer { running: true; interval: 50; onTriggered: root.settled = true }
    Behavior on height { enabled: root.settled; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

    // Looking for networks costs air time, so only while they are listed.
    Binding { target: Devices.wifi; property: "scannerEnabled"; value: root.wifi && root.on; when: Devices.wifi !== null }
    Component.onDestruction: if (Devices.wifi) Devices.wifi.scannerEnabled = false

    readonly property var networks: [...(Devices.wifi?.networks.values ?? [])].filter(network => network.name)
        .sort((a, b) => b.connected - a.connected || b.known - a.known || a.name.localeCompare(b.name))
        .map(network => ({
            title: network.name, on: network.connected, icon: Devices.strength(network),
            // Known networks connect here; a new one needs its password.
            detail: network.stateChanging ? Theme.tr("Connecting…", "Verbinde …") : network.known ? "" : Theme.tr("Set up…", "Einrichten …"),
            run: () => network.connected ? network.disconnect() : network.known ? network.connect() : root.leave(() => Session.settings("wifi")),
        }))
    readonly property var devices: [...Devices.paired].sort((a, b) => b.connected - a.connected || a.name.localeCompare(b.name)).map(device => ({
        title: device.name, on: device.connected, icon: "bluetooth-active-symbolic",
        detail: device.state === BluetoothDeviceState.Connecting ? Theme.tr("Connecting…", "Verbinde …")
            : device.batteryAvailable ? `${Math.round(device.battery * 100)} %` : "",
        run: () => device.connected ? device.disconnect() : device.connect(),
    }))
    readonly property var outputs: Pipewire.nodes.values.filter(node => node.isSink && !node.isStream && node.audio).map(node => ({
        title: node.description || node.nickname || node.name, icon: "audio-speakers-symbolic", on: node === Audio.sink,
        run: () => Pipewire.preferredDefaultAudioSink = node,
    }))
    readonly property var power: [
        { title: Theme.tr("Suspend", "Bereitschaft"), icon: "weather-clear-night-symbolic", run: () => root.leave(() => Quickshell.execDetached(["systemctl", "suspend"])) },
        { title: Theme.tr("Log Out", "Abmelden"), icon: "system-log-out-symbolic", run: () => Quickshell.execDetached(["uwsm", "stop"]) },
        { title: Theme.tr("Restart", "Neu starten"), icon: "system-reboot-symbolic", run: () => Quickshell.execDetached(["systemctl", "reboot"]) },
        { title: Theme.tr("Power Off", "Ausschalten"), icon: "system-shutdown-symbolic", run: () => Quickshell.execDetached(["systemctl", "poweroff"]) },
    ]

    MouseArea { anchors.fill: parent }
    Column {
        id: content
        x: 8; y: 8
        width: parent.width - 16

        Item {
            width: parent.width
            height: 42
            RoundButton {
                id: arrow
                visible: root.nested
                x: 2
                anchors.verticalCenter: parent.verticalCenter
                plain: true
                size: 14
                icon: "go-previous-symbolic"
                onClicked: root.back()
            }
            Label {
                x: root.nested ? arrow.x + arrow.width + 6 : 14
                anchors.verticalCenter: parent.verticalCenter
                text: root.wifi ? Theme.tr("Wi-Fi", "WLAN") : root.bluetooth ? "Bluetooth" : root.kind === "sound" ? Theme.tr("Sound", "Ton") : Theme.tr("Power", "Ein/Aus")
                font { weight: Font.DemiBold; pixelSize: 15 }
            }
            Switch {
                visible: root.radio
                enabled: root.present
                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                on: root.on
                onClicked: if (root.wifi) Networking.wifiEnabled = !root.on; else Devices.bluetooth.enabled = !root.on
            }
        }
        VolumeSlider { visible: root.kind === "sound"; width: parent.width - 22 }
        Choices {
            width: parent.width
            entries: root.wifi ? (root.on ? root.networks : []) : root.bluetooth ? (root.on ? root.devices : []) : root.kind === "sound" ? root.outputs : root.power
            empty: root.radio && !root.present ? Theme.tr("No adapter", "Kein Adapter") : root.radio && !root.on ? Theme.tr("Off", "Aus")
                : root.wifi ? Theme.tr("Looking for networks…", "Suche nach Netzwerken …") : root.bluetooth ? Theme.tr("No devices", "Keine Geräte") : Theme.tr("No outputs", "Keine Ausgabegeräte")
        }
        Item {
            visible: root.kind !== "power"
            width: parent.width
            height: 13
            Rectangle { anchors.centerIn: parent; width: parent.width - 28; height: 1; color: Theme.line }
        }
        Choices {
            visible: root.kind !== "power"
            width: parent.width
            entries: [
                ...(root.wifi && Devices.wired ? [{ title: Theme.tr("Wired", "Kabel"), icon: "network-wired-symbolic", on: true, run: () => root.leave(() => Session.settings("network")) }] : []),
                root.wifi ? { title: Theme.tr("Wi-Fi Settings…", "WLAN-Einstellungen …"), icon: "emblem-system-symbolic", run: () => root.leave(() => Session.settings("wifi")) }
                    : root.bluetooth ? { title: Theme.tr("Pair a device…", "Gerät koppeln …"), icon: "list-add-symbolic", run: () => root.leave(() => Session.settings("bluetooth")) }
                    : { title: Theme.tr("Sound Settings…", "Ton-Einstellungen …"), icon: "emblem-system-symbolic", run: () => root.leave(() => Session.settings("sound")) },
            ]
        }
    }
}
