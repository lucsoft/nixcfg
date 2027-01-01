import QtQuick
import Quickshell.Widgets

// A line in a menu: the tray's, or a window's.
MouseArea {
    id: entry
    property string text
    property string mark
    property string picture
    property string keys
    property bool more: false
    // Room for marks, where any line has one.
    property bool inset: false
    property bool lit: containsMouse
    width: parent.width
    height: 34
    hoverEnabled: true
    opacity: enabled ? 1 : 0.4
    readonly property real wanted: label.implicitWidth + label.x + (more ? 40 : hint.visible ? hint.implicitWidth + 42 : 18)
    Rectangle { anchors.fill: parent; radius: 14; color: entry.lit && entry.enabled ? Theme.hover : "transparent" }
    Symbol { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 14; visible: !!entry.mark; name: entry.mark }
    IconImage { x: 11; anchors.verticalCenter: parent.verticalCenter; width: 16; height: 16; visible: !entry.mark && !!entry.picture; source: entry.picture }
    Label {
        id: label
        x: entry.inset ? 36 : 14
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, parent.width - x - (entry.more ? 34 : hint.visible ? hint.implicitWidth + 30 : 12))
        text: entry.text
        textFormat: Text.PlainText
    }
    Label {
        id: hint
        anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
        visible: !!entry.keys && !entry.more
        text: entry.keys
        textFormat: Text.PlainText
        font.pixelSize: 12
        color: Theme.muted
    }
    Symbol { anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } size: 12; visible: entry.more; name: "go-next-symbolic" }
}
