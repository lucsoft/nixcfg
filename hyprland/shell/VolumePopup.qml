import QtQuick
import Quickshell
import Quickshell.Wayland

// How loud it is, for a moment after a change, also over a fullscreen game.
PanelWindow {
    id: root
    property bool open: false
    function show(): void { if (["control", "sound"].includes(Session.panel)) return; open = true; hide.restart(); }

    screen: Quickshell.screens.find(screen => screen.name === Session.monitor?.name) ?? null
    WlrLayershell.namespace: "glass-volume"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors.bottom: true
    margins.bottom: 110
    implicitWidth: 340
    implicitHeight: 76
    color: "transparent"
    mask: Region {}
    visible: card.opacity > 0

    Timer { id: hide; interval: 1500; onTriggered: root.open = false }
    Connections { target: Audio; function onChanged(): void { root.show(); } }

    Glass {
        id: card
        width: parent.width
        height: 56
        y: root.open ? 0 : 20
        opacity: root.open ? 1 : 0
        radius: height / 2
        color: Theme.card
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Symbol {
            id: icon
            anchors { left: parent.left; leftMargin: 22; verticalCenter: parent.verticalCenter }
            size: 20
            name: Audio.icon
        }
        Rectangle {
            anchors { left: icon.right; leftMargin: 16; right: percent.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            height: 6
            radius: 3
            color: Theme.line
            Rectangle {
                width: parent.width * Math.min(1, Audio.volume)
                height: parent.height
                radius: parent.radius
                color: Theme.text
                opacity: Audio.muted ? 0.35 : 1
                Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            }
        }
        Label {
            id: percent
            anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
            width: 48
            horizontalAlignment: Text.AlignRight
            text: Audio.muted ? Theme.tr("Muted", "Stumm") : Math.round(Audio.volume * 100) + " %"
        }
    }
}
