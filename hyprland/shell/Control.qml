import QtQuick
import Quickshell
import Quickshell.Networking
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import Quickshell.Widgets

// The control center, with the notifications under it. No panel around it: every
// control is a piece of glass of its own.
Item {
    id: root
    // What has taken the place of the controls: "", "wifi", "bluetooth", "sound" or "power".
    property string page: ""
    property string pageShown: ""
    onPageChanged: if (page) pageShown = page
    property real turned: page ? 1 : 0
    Behavior on turned { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
    onTurnedChanged: if (turned === 0 && !page) pageShown = ""
    function leave(run: var): void { Session.close(); run(); }

    focus: true
    Component.onCompleted: forceActiveFocus()
    Keys.onEscapePressed: page ? page = "" : Session.closePanel()

    readonly property var player: Mpris.players.values.find(player => player.isPlaying) ?? Mpris.players.values.find(player => player.trackTitle) ?? null
    readonly property var profiles: [
        { value: PowerProfile.PowerSaver, name: Theme.tr("Power Saver", "Energiesparen"), icon: "power-profile-power-saver-symbolic" },
        { value: PowerProfile.Balanced, name: Theme.tr("Balanced", "Ausgeglichen"), icon: "power-profile-balanced-symbolic" },
        { value: PowerProfile.Performance, name: Theme.tr("Performance", "Leistung"), icon: "power-profile-performance-symbolic" },
    ].filter(profile => profile.value !== PowerProfile.Performance || PowerProfiles.hasPerformanceProfile)
    readonly property int profile: Math.max(0, profiles.findIndex(profile => profile.value === PowerProfiles.profile))

    SystemClock { id: clock; precision: SystemClock.Minutes }

    Loader {
        active: root.pageShown !== ""
        visible: opacity > 0
        enabled: root.page !== ""
        anchors { top: parent.top; topMargin: 62; right: parent.right; rightMargin: 14 }
        width: 372
        opacity: Math.max(0, 1.6 * root.turned - 0.6)
        scale: 0.94 + 0.06 * root.turned
        transformOrigin: Item.Top
        sourceComponent: Details { kind: root.pageShown; nested: true; onBack: root.page = "" }
    }

    Item {
        anchors.fill: parent
        visible: opacity > 0
        enabled: root.page === ""
        opacity: 1 - Math.min(1, 1.6 * root.turned)

        Column {
            id: side
            readonly property real half: (width - spacing) / 2
            width: 372
            anchors { top: parent.top; topMargin: 62; right: parent.right; rightMargin: 14 - 40 * (1 - Session.panelProgress) }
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
                        detail: !Devices.wifi ? Theme.tr("No adapter", "Kein Adapter") : !on ? Theme.tr("Off", "Aus")
                            : Devices.network?.name ?? Theme.tr("Not connected", "Nicht verbunden")
                        more: true
                        onToggled: if (Devices.wifi) Networking.wifiEnabled = !on
                        onExpand: root.page = "wifi"
                    }
                    Tile {
                        width: side.half
                        title: "Bluetooth"
                        icon: on ? "bluetooth-active-symbolic" : "bluetooth-disabled-symbolic"
                        on: Devices.bluetooth?.enabled ?? false
                        detail: {
                            const connected = Devices.paired.filter(device => device.connected);
                            return !Devices.bluetooth ? Theme.tr("No adapter", "Kein Adapter") : !on ? Theme.tr("Off", "Aus")
                                : connected.length > 1 ? Theme.tr(`${connected.length} devices`, `${connected.length} Geräte`)
                                : connected[0]?.name ?? Theme.tr("On", "Ein");
                        }
                        more: true
                        onToggled: if (Devices.bluetooth) Devices.bluetooth.enabled = !on
                        onExpand: root.page = "bluetooth"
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
                VolumeSlider { anchors { left: parent.left; right: outputs.left } }
                MouseArea {
                    id: outputs
                    anchors.right: parent.right
                    width: 54; height: parent.height
                    onClicked: root.page = "sound"
                    Symbol {
                        anchors.centerIn: parent
                        size: 14
                        name: "go-next-symbolic"
                    }
                }
            }
            Row {
                spacing: side.spacing
                Repeater {
                    model: [
                        { icon: "weather-clear-night-symbolic", lit: () => Appearance.dark, run: () => Appearance.toggle() },
                        // After the controls have faded out.
                        { icon: "applets-screenshooter-symbolic", run: () => root.leave(() => Session.run(["sh", "-c", "sleep 0.4; exec grimblast --freeze copysave area"])) },
                        { icon: "emblem-system-symbolic", run: () => root.leave(() => Session.settings("")) },
                        { icon: "system-lock-screen-symbolic", run: () => root.leave(() => Session.run(["loginctl", "lock-session"])) },
                        { icon: "system-shutdown-symbolic", run: () => { root.page = "power"; } },
                    ]
                    delegate: RoundButton {
                        required property var modelData
                        width: (side.width - 4 * side.spacing) / 5; height: 56
                        icon: modelData.icon
                        on: modelData.lit?.() ?? false
                        onClicked: modelData.run()
                    }
                }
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
}
