import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Widgets

// The control center, with the notifications under it. No panel around it: every
// control is a piece of glass of its own.
Item {
    id: root
    // Which list is folded out: "", "wifi", "bluetooth", "output" or "power".
    property string list: ""
    function fold(name: string): void { list = list === name ? "" : name; }
    function leave(run: var): void { Session.close(); run(); }

    focus: true
    Component.onCompleted: forceActiveFocus()
    Keys.onEscapePressed: Session.close()

    readonly property var wifi: Networking.devices.values.find(device => device.type === DeviceType.Wifi) ?? null
    readonly property var wired: Networking.devices.values.find(device => device.type === DeviceType.Wired && device.connected) ?? null
    readonly property var network: wifi?.networks.values.find(network => network.connected) ?? null
    readonly property var bluetooth: Bluetooth.defaultAdapter
    readonly property var paired: bluetooth?.devices.values.filter(device => device.paired) ?? []
    readonly property var player: Mpris.players.values.find(player => player.isPlaying) ?? Mpris.players.values.find(player => player.trackTitle) ?? null
    readonly property var profiles: [
        { value: PowerProfile.PowerSaver, name: Theme.tr("Power Saver", "Energiesparen"), icon: "power-profile-power-saver-symbolic" },
        { value: PowerProfile.Balanced, name: Theme.tr("Balanced", "Ausgeglichen"), icon: "power-profile-balanced-symbolic" },
        { value: PowerProfile.Performance, name: Theme.tr("Performance", "Leistung"), icon: "power-profile-performance-symbolic" },
    ].filter(profile => profile.value !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile)
    readonly property int profile: Math.max(0, profiles.findIndex(profile => profile.value === PowerProfiles.profile))

    // Looking for networks costs air time, so only while the list is open.
    Binding { target: root.wifi; property: "scannerEnabled"; value: root.list === "wifi"; when: root.wifi !== null }
    SystemClock { id: clock; precision: SystemClock.Minutes }

    Column {
        id: side
        readonly property real cell: (width - 3 * spacing) / 4
        readonly property real half: 2 * cell + spacing
        width: 372
        anchors { top: parent.top; topMargin: 62; right: parent.right; rightMargin: 14 - 40 * (1 - Session.progress) }
        spacing: 12

        Row {
            spacing: side.spacing
            Column {
                spacing: side.spacing
                Tile {
                    width: side.half
                    title: Theme.tr("Wi-Fi", "WLAN")
                    icon: on ? "network-wireless-signal-excellent-symbolic" : "network-wireless-offline-symbolic"
                    on: Networking.wifiEnabled
                    detail: !root.wifi ? Theme.tr("No adapter", "Kein Adapter") : !on ? Theme.tr("Off", "Aus")
                        : root.network?.name ?? Theme.tr("Not connected", "Nicht verbunden")
                    more: on && root.wifi !== null
                    expanded: root.list === "wifi"
                    onToggled: { Networking.wifiEnabled = !on; if (expanded) root.list = ""; }
                    onExpand: root.fold("wifi")
                }
                Tile {
                    width: side.half
                    title: "Bluetooth"
                    icon: on ? "bluetooth-active-symbolic" : "bluetooth-disabled-symbolic"
                    on: root.bluetooth?.enabled ?? false
                    detail: {
                        const connected = root.paired.filter(device => device.connected);
                        return !root.bluetooth ? Theme.tr("No adapter", "Kein Adapter") : !on ? Theme.tr("Off", "Aus")
                            : connected.length > 1 ? Theme.tr(`${connected.length} devices`, `${connected.length} Geräte`)
                            : connected[0]?.name ?? Theme.tr("On", "Ein");
                    }
                    more: on
                    expanded: root.list === "bluetooth"
                    onToggled: { if (root.bluetooth) root.bluetooth.enabled = !on; if (expanded) root.list = ""; }
                    onExpand: root.fold("bluetooth")
                }
            }
            Glass {
                id: media
                width: side.half
                height: 2 * 64 + side.spacing
                radius: 32
                color: Theme.card
                MouseArea { anchors.fill: parent }
                ClippingRectangle {
                    id: cover
                    x: 16; y: 16
                    width: 44; height: 44; radius: 12
                    color: Theme.hover
                    Symbol { anchors.centerIn: parent; size: 20; name: "audio-x-generic-symbolic"; visible: art.status !== Image.Ready }
                    Image { id: art; anchors.fill: parent; source: root.player?.trackArtUrl ?? ""; fillMode: Image.PreserveAspectCrop; sourceSize: Qt.size(88, 88); asynchronous: true }
                }
                Column {
                    anchors { left: cover.right; leftMargin: 10; right: parent.right; rightMargin: 14; verticalCenter: cover.verticalCenter }
                    spacing: 1
                    Label { width: parent.width; text: root.player?.trackTitle || root.player?.identity || Theme.tr("Not playing", "Keine Wiedergabe"); font { weight: Font.DemiBold; pixelSize: 13 } textFormat: Text.PlainText; wrapMode: root.player?.trackArtist ? Text.NoWrap : Text.Wrap; maximumLineCount: 2 }
                    Label { width: parent.width; visible: !!text; text: root.player?.trackArtist ?? ""; color: Theme.muted; font.pixelSize: 12; textFormat: Text.PlainText }
                }
                Row {
                    anchors { bottom: parent.bottom; bottomMargin: 14; horizontalCenter: parent.horizontalCenter }
                    spacing: 6
                    Repeater {
                        model: [
                            { icon: "media-skip-backward-symbolic", able: root.player?.canGoPrevious, run: () => root.player.previous() },
                            { icon: root.player?.isPlaying ? "media-playback-pause-symbolic" : "media-playback-start-symbolic", able: root.player?.canTogglePlaying, run: () => root.player.togglePlaying() },
                            { icon: "media-skip-forward-symbolic", able: root.player?.canGoNext, run: () => root.player.next() },
                        ]
                        delegate: RoundButton { required property var modelData; width: 42; height: 42; icon: modelData.icon; enabled: !!modelData.able; plain: true; onClicked: modelData.run() }
                    }
                }
            }
        }
        Choices {
            width: parent.width
            open: root.list === "wifi"
            empty: Theme.tr("Looking for networks…", "Suche nach Netzwerken …")
            // Known networks connect here; a new one needs its password.
            entries: [...(root.wifi?.networks.values ?? [])].filter(network => network.name)
                .sort((a, b) => b.connected - a.connected || b.known - a.known || b.signalStrength - a.signalStrength)
                .slice(0, 7).map(network => ({
                    title: network.name, on: network.connected,
                    icon: `network-wireless-signal-${network.signalStrength > 0.75 ? "excellent" : network.signalStrength > 0.5 ? "good" : network.signalStrength > 0.25 ? "ok" : "weak"}-symbolic`,
                    detail: network.stateChanging ? Theme.tr("Connecting…", "Verbinde …") : network.known ? "" : Theme.tr("Set up…", "Einrichten …"),
                    run: () => network.connected ? network.disconnect() : network.known ? network.connect() : root.leave(() => Session.settings("wifi")),
                }))
        }
        Choices {
            width: parent.width
            open: root.list === "bluetooth"
            entries: [...root.paired].sort((a, b) => b.connected - a.connected || a.name.localeCompare(b.name)).slice(0, 7).map(device => ({
                title: device.name, on: device.connected, icon: "bluetooth-active-symbolic",
                detail: device.state === BluetoothDeviceState.Connecting ? Theme.tr("Connecting…", "Verbinde …")
                    : device.batteryAvailable ? `${Math.round(device.battery * 100)} %` : "",
                run: () => device.connected ? device.disconnect() : device.connect(),
            })).concat([{
                title: Theme.tr("Pair a device…", "Gerät koppeln …"), icon: "list-add-symbolic",
                run: () => root.leave(() => Session.settings("bluetooth")),
            }])
        }

        Row {
            spacing: side.spacing
            Tile {
                width: side.half
                title: Theme.tr("Do Not Disturb", "Nicht stören")
                icon: on ? "notifications-disabled-symbolic" : "preferences-system-notifications-symbolic"
                on: Notices.quiet
                detail: on ? Theme.tr("On", "Ein") : Theme.tr("Off", "Aus")
                onToggled: Notices.quiet = !on
            }
            Tile {
                width: side.half
                title: Theme.tr("Power Mode", "Energiemodus")
                icon: root.profiles[root.profile].icon
                on: PowerProfiles.profile !== PowerProfile.Balanced
                detail: root.profiles[root.profile].name
                onToggled: PowerProfiles.profile = root.profiles[(root.profile + 1) % root.profiles.length].value
            }
        }

        Glass {
            width: parent.width
            height: 56
            radius: height / 2
            color: Theme.card
            MouseArea {
                id: mute
                width: 54; height: parent.height
                onClicked: if (Audio.sink?.audio) Audio.sink.audio.muted = !Audio.muted
                Symbol { anchors.centerIn: parent; size: 18; name: Audio.icon }
            }
            MouseArea {
                id: slider
                anchors { left: mute.right; right: outputs.left; top: parent.top; bottom: parent.bottom }
                function set(x: real): void { if (Audio.sink?.audio) Audio.sink.audio.volume = Math.max(0, Math.min(1, x / width)); }
                onPressed: mouse => set(mouse.x)
                onPositionChanged: mouse => set(mouse.x)
                onWheel: event => Audio.step(Math.sign(event.angleDelta.y) * 0.05)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width; height: 8; radius: 4
                    color: Theme.line
                    Rectangle {
                        width: Math.max(height, parent.width * Math.min(1, Audio.volume)); height: parent.height; radius: 4
                        color: Theme.text
                        opacity: Audio.muted ? 0.35 : 1
                    }
                }
                Rectangle {
                    x: Math.min(1, Audio.volume) * parent.width - width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: 20; height: 20; radius: 10
                    color: Theme.text
                }
            }
            MouseArea {
                id: outputs
                anchors.right: parent.right
                width: 54; height: parent.height
                onClicked: root.fold("output")
                Symbol {
                    anchors.centerIn: parent
                    size: 14
                    name: "go-next-symbolic"
                    rotation: root.list === "output" ? 90 : 0
                    Behavior on rotation { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                }
            }
        }
        Choices {
            width: parent.width
            open: root.list === "output"
            empty: Theme.tr("No outputs", "Keine Ausgabegeräte")
            entries: Pipewire.nodes.values.filter(node => node.isSink && !node.isStream && node.audio).map(node => ({
                title: node.description || node.nickname || node.name, icon: "audio-speakers-symbolic", on: node === Audio.sink,
                run: () => Pipewire.preferredDefaultAudioSink = node,
            }))
        }

        Row {
            spacing: side.spacing
            Repeater {
                model: [
                    // After the controls have faded out.
                    { icon: "applets-screenshooter-symbolic", run: () => root.leave(() => Session.run(["sh", "-c", "sleep 0.4; exec grimblast --freeze copysave area"])) },
                    { icon: "emblem-system-symbolic", run: () => root.leave(() => Session.settings("")) },
                    { icon: "system-lock-screen-symbolic", run: () => root.leave(() => Session.run(["loginctl", "lock-session"])) },
                    { icon: "system-shutdown-symbolic", run: () => root.fold("power") },
                ]
                delegate: RoundButton {
                    required property var modelData
                    width: side.cell; height: 56
                    icon: modelData.icon
                    onClicked: modelData.run()
                }
            }
        }
        Choices {
            width: parent.width
            open: root.list === "power"
            entries: [
                { title: Theme.tr("Suspend", "Bereitschaft"), icon: "weather-clear-night-symbolic", run: () => root.leave(() => Quickshell.execDetached(["systemctl", "suspend"])) },
                { title: Theme.tr("Log Out", "Abmelden"), icon: "system-log-out-symbolic", run: () => Quickshell.execDetached(["uwsm", "stop"]) },
                { title: Theme.tr("Restart", "Neu starten"), icon: "system-reboot-symbolic", run: () => Quickshell.execDetached(["systemctl", "reboot"]) },
                { title: Theme.tr("Power Off", "Ausschalten"), icon: "system-shutdown-symbolic", run: () => Quickshell.execDetached(["systemctl", "poweroff"]) },
            ]
        }

        Item {
            width: parent.width
            height: 34
            Glass {
                width: heading.width + 32; height: parent.height
                radius: height / 2
                color: Theme.card
                Label {
                    id: heading
                    anchors.centerIn: parent
                    text: Notices.all.length ? Theme.tr("Notifications", "Mitteilungen") : Theme.tr("No notifications", "Keine Mitteilungen")
                    color: Notices.all.length ? Theme.text : Theme.muted
                    font { weight: Font.DemiBold; pixelSize: 13 }
                }
            }
            Glass {
                visible: Notices.all.length > 0
                anchors.right: parent.right
                width: clear.width + 32; height: parent.height
                radius: height / 2
                color: sweep.containsMouse ? Theme.raised : Theme.card
                Label { id: clear; anchors.centerIn: parent; text: Theme.tr("Clear all", "Alle löschen"); font.pixelSize: 13 }
                MouseArea { id: sweep; anchors.fill: parent; hoverEnabled: true; onClicked: Notices.clear() }
            }
        }
    }

    ListView {
        anchors { top: side.bottom; topMargin: side.spacing; bottom: parent.bottom; left: side.left; right: side.right }
        // Between and below the cards a click closes, as everywhere else.
        interactive: contentHeight > height
        clip: true
        spacing: 10
        bottomMargin: 14
        boundsBehavior: Flickable.StopAtBounds
        model: ScriptModel { values: Notices.all }
        delegate: Glass {
            id: card
            required property var modelData
            width: ListView.view.width
            height: notice.height
            radius: 28
            color: row.containsMouse || close.hovered ? Theme.raised : Theme.card
            MouseArea {
                id: row
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: event => {
                    if (event.button === Qt.RightButton) card.modelData.dismiss();
                    else root.leave(() => Notices.pick(card.modelData));
                }
            }
            Notice { id: notice; width: parent.width; notification: card.modelData; age: close.visible ? "" : Notices.age(card.modelData, clock.date) }
            RoundButton {
                id: close
                visible: row.containsMouse || hovered
                anchors { right: parent.right; top: parent.top; margins: 8 }
                width: 28; height: 28
                plain: true
                size: 12
                icon: "window-close-symbolic"
                onClicked: card.modelData.dismiss()
            }
        }
    }
}
