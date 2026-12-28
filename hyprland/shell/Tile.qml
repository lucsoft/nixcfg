import QtQuick

// A switch in the control center. The arrow opens the list behind it.
Glass {
    id: root
    property string icon
    property string title
    property string detail
    property bool on: false
    property bool more: false
    property bool expanded: false
    signal toggled
    signal expand

    height: 64
    radius: height / 2
    color: area.containsMouse ? Theme.raised : Theme.card
    Behavior on color { ColorAnimation { duration: 120 } }

    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: root.toggled() }
    Rectangle {
        id: badge
        anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
        width: 42; height: 42; radius: 21
        color: root.on ? Theme.text : Theme.hover
        Behavior on color { ColorAnimation { duration: 160 } }
        Symbol { anchors.centerIn: parent; size: 18; name: root.icon; color: root.on ? "#1c1c1c" : Theme.text }
    }
    Column {
        anchors { left: badge.right; leftMargin: 10; right: parent.right; rightMargin: root.more ? 32 : 16; verticalCenter: parent.verticalCenter }
        spacing: 1
        Label { width: parent.width; text: root.title; font.weight: Font.DemiBold }
        Label { width: parent.width; text: root.detail; color: Theme.muted; font.pixelSize: 12 }
    }
    MouseArea {
        visible: root.more
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
        width: 40
        onClicked: root.expand()
        Symbol {
            anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
            size: 14
            name: "go-next-symbolic"
            rotation: root.expanded ? 90 : 0
            Behavior on rotation { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        }
    }
}
