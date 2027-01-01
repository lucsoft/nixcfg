import QtQuick

// An icon to click, on glass of its own or, `plain`, on what is there already.
Item {
    id: root
    property string icon
    property int size: 18
    property bool plain: false
    property bool on: false
    readonly property alias hovered: area.containsMouse
    signal clicked

    width: 36
    height: 36
    opacity: enabled ? 1 : 0.35
    Loader {
        anchors.fill: parent
        sourceComponent: root.plain ? flat : glass
        Component { id: glass; Glass { radius: height / 2; color: root.on ? Theme.text : root.hovered ? Theme.raised : Theme.card } }
        Component { id: flat; Rectangle { radius: height / 2; color: root.hovered ? Theme.hover : "transparent" } }
    }
    Symbol { anchors.centerIn: parent; name: root.icon; size: root.size; color: root.on ? Theme.inverse : Theme.text }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: root.clicked() }
}
