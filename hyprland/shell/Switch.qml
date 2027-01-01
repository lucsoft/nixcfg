import QtQuick

MouseArea {
    id: root
    property bool on: false
    width: 42; height: 26
    opacity: enabled ? 1 : 0.4
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: root.on ? Theme.text : Theme.line
        Behavior on color { ColorAnimation { duration: 160 } }
        Rectangle {
            x: root.on ? parent.width - width - 3 : 3
            anchors.verticalCenter: parent.verticalCenter
            width: 20; height: 20; radius: 10
            color: root.on ? Theme.inverse : Theme.knob
            Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
        }
    }
}
