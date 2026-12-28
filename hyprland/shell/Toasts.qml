import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Wayland

// New notifications, top right, on the focused monitor.
PanelWindow {
    screen: Quickshell.screens.find(screen => screen.name === Session.monitor?.name) ?? null
    WlrLayershell.namespace: "glass-toasts"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; right: true }
    margins { top: 62; right: 14 }
    implicitWidth: 372
    implicitHeight: Math.max(1, stack.height)
    color: "transparent"
    visible: Notices.popups.length > 0

    Column {
        id: stack
        width: parent.width
        spacing: 10
        Repeater {
            model: ScriptModel { values: Notices.popups }
            delegate: Glass {
                id: toast
                required property var modelData
                width: stack.width
                height: notice.height
                radius: 28
                color: Theme.card

                Timer {
                    running: toast.modelData.urgency !== NotificationUrgency.Critical
                    interval: toast.modelData.expireTimeout > 0 ? toast.modelData.expireTimeout : 6000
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
}
