import QtQuick
import Quickshell.Wayland

// A window, live. Resizing the window ends the capture, so start it again and
// show a still until it is back.
Item {
    id: root
    required property var source
    readonly property bool hasContent: live.hasContent

    ScreencopyView { anchors.fill: parent; captureSource: root.source; visible: !live.hasContent }
    ScreencopyView {
        id: live
        property bool off: false
        anchors.fill: parent
        captureSource: off ? null : root.source
        live: true
        onHasContentChanged: retry.interval = 40
    }
    Timer {
        id: retry
        running: root.source && !live.hasContent
        interval: 40
        repeat: true
        // Longer each time, in case the picture is only slow to come.
        onTriggered: { interval = Math.min(1000, interval * 2); live.off = true; live.off = false; }
    }
}
