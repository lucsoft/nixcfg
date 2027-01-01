import QtQuick

// Mutes at the speaker, drags along the line.
Item {
    id: root
    height: 56
    MouseArea {
        id: mute
        width: 54; height: parent.height
        onClicked: if (Audio.sink?.audio) Audio.sink.audio.muted = !Audio.muted
        Symbol { anchors.centerIn: parent; size: 18; name: Audio.icon }
    }
    MouseArea {
        anchors { left: mute.right; right: parent.right; top: parent.top; bottom: parent.bottom }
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
            color: Theme.knob
            border { width: 1; color: Qt.rgba(0, 0, 0, 0.16 * Theme.day) }
        }
    }
}
