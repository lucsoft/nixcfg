import QtQuick

// A switch in the control center. With `more` behind it, only its icon switches,
// and the rest opens that.
Glass {
    id: root
    property string icon
    property string title
    property string detail
    property bool on: false
    property bool more: false
    signal toggled
    signal expand

    height: 64
    radius: height / 2
    color: area.containsMouse ? Theme.raised : Theme.card
    Behavior on color { ColorAnimation { duration: 120 } }

    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: root.more ? root.expand() : root.toggled() }
    Rectangle {
        id: badge
        anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
        width: 42; height: 42; radius: 21
        color: root.on ? Theme.text : Theme.hover
        Behavior on color { ColorAnimation { duration: 160 } }
        Symbol { anchors.centerIn: parent; size: 18; name: root.icon; color: root.on ? Theme.inverse : Theme.text }
        MouseArea { anchors { fill: parent; margins: -8 } enabled: root.more; onClicked: root.toggled() }
    }
    Column {
        anchors { left: badge.right; leftMargin: 10; right: parent.right; rightMargin: root.more ? 32 : 16; verticalCenter: parent.verticalCenter }
        spacing: 1
        Label { width: parent.width; text: root.title; font.weight: Font.DemiBold }
        Label { width: parent.width; text: root.detail; color: Theme.muted; font.pixelSize: 12 }
    }
    Symbol {
        visible: root.more
        anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
        size: 14
        name: "go-next-symbolic"
    }
}
