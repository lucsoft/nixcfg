import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Wayland

// New notifications, top right, on the focused monitor. They fly in from the
// edge of the screen, and back out to it.
PanelWindow {
    id: root
    readonly property bool some: Notices.popups.length > 0
    onSomeChanged: if (!some) gone.restart()
    Timer { id: gone; interval: 400 }

    screen: Quickshell.screens.find(screen => screen.name === Session.monitor?.name) ?? null
    WlrLayershell.namespace: "glass-toasts"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; right: true }
    implicitWidth: 372 + 2 * 14
    color: "transparent"
    visible: some || gone.running
    mask: Region { x: stack.x; y: stack.y; width: stack.width; height: root.some ? Math.min(stack.height, stack.contentHeight) : 0 }

    ListView {
        id: stack
        x: 14; y: 62
        width: 372
        height: parent.height - y
        interactive: false
        spacing: 10
        // The first one would fly before there is a surface to see it on.
        model: ScriptModel { values: root.backingWindowVisible ? Notices.popups : [] }

        add: Transition {
            SequentialAnimation {
                PropertyAction { property: "x"; value: stack.width + 14 }
                PauseAnimation { duration: 80 }
                NumberAnimation { property: "x"; to: 0; duration: 560; easing.type: Easing.OutQuint }
            }
        }
        remove: Transition { NumberAnimation { property: "x"; to: stack.width + 14; duration: 300; easing.type: Easing.InCubic } }
        // One pushed aside while still flying in has to arrive all the same.
        addDisplaced: Transition { NumberAnimation { properties: "x,y"; duration: 380; easing.type: Easing.OutQuint } }
        removeDisplaced: Transition {
            SequentialAnimation {
                PauseAnimation { duration: 200 }
                NumberAnimation { properties: "x,y"; duration: 380; easing.type: Easing.OutQuint }
            }
        }

        delegate: Glass {
            id: toast
            required property var modelData
            width: stack.width
            height: notice.height
            radius: 28
            color: Theme.card

            Timer {
                running: toast.modelData?.urgency !== NotificationUrgency.Critical
                interval: toast.modelData?.expireTimeout > 0 ? toast.modelData.expireTimeout : 6000
                onTriggered: Notices.timeOut(toast.modelData)
            }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: event => event.button === Qt.LeftButton ? Notices.pick(toast.modelData) : toast.modelData.dismiss()
            }
            Notice { id: notice; width: parent.width; notification: toast.modelData }
        }
    }
}
