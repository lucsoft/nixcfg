import QtQuick

// Network, volume, and the clock with the control center, on the right of the
// menu bar. Each opens its own menu.
Row {
    id: root
    property alias time: hour.text

    component Button: MouseArea {
        id: button
        property string icon
        property string panel
        width: 32; height: 32
        hoverEnabled: true
        onClicked: Session.drop(panel, mapToItem(null, width / 2, 0).x)
        Rectangle { anchors.fill: parent; radius: height / 2; color: button.containsMouse || Session.panel === button.panel ? Theme.hover : "transparent" }
        Symbol { anchors.centerIn: parent; visible: !!button.icon; name: button.icon }
    }

    Button {
        panel: "wifi"
        icon: Devices.wired ? "network-wired-symbolic" : Devices.network ? Devices.strength(Devices.network) : "network-offline-symbolic"
    }
    Button {
        panel: "sound"
        icon: Audio.icon
        onWheel: event => Audio.step(Math.sign(event.angleDelta.y) * 0.05)
    }
    Button {
        panel: "control"
        width: row.width + 20
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 12
            Symbol {
                anchors.verticalCenter: parent.verticalCenter
                visible: Notices.quiet || Notices.unseen
                name: Notices.quiet ? "notifications-disabled-symbolic" : "preferences-system-notifications-symbolic"
            }
            // Two switches, the sign macOS has for it.
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Repeater {
                    model: 2
                    Rectangle {
                        required property int index
                        width: 15; height: 7; radius: 3.5
                        color: "transparent"
                        border { width: 1.2; color: Theme.text }
                        Rectangle { x: parent.index ? 1.5 : parent.width - width - 1.5; y: 1.5; width: 4; height: 4; radius: 2; color: Theme.text }
                    }
                }
            }
            Label { id: hour; anchors.verticalCenter: parent.verticalCenter; visible: !!text; font.weight: Font.Medium }
        }
    }
}
