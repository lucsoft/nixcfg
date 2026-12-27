import QtQuick
import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Wayland
import Quickshell.Widgets

// Notifications, top right, on the focused monitor.
PanelWindow {
    id: root
    screen: Quickshell.screens.find(screen => screen.name === Session.monitor?.name) ?? null
    WlrLayershell.namespace: "glass-toasts"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; right: true }
    margins { top: 62; right: 14 }
    implicitWidth: 400
    implicitHeight: Math.max(1, stack.height)
    color: "transparent"
    visible: server.trackedNotifications.values.length > 0

    NotificationServer {
        id: server
        bodySupported: true
        actionsSupported: true
        imageSupported: true
        onNotification: notification => notification.tracked = true
    }
    Column {
        id: stack
        width: parent.width
        spacing: 10
        Repeater {
            model: server.trackedNotifications
            delegate: Rectangle {
                id: toast
                required property var modelData
                width: stack.width
                height: Math.max(72, words.height + 28)
                radius: 24
                color: Theme.card

                Timer {
                    running: toast.modelData.urgency !== NotificationUrgency.Critical
                    interval: toast.modelData.expireTimeout > 0 ? toast.modelData.expireTimeout : 6000
                    onTriggered: toast.modelData.expire()
                }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: event => {
                        const action = toast.modelData.actions.find(action => action.identifier === "default");
                        if (event.button === Qt.LeftButton && action) action.invoke();
                        else toast.modelData.dismiss();
                    }
                }
                IconImage {
                    id: picture
                    x: 16; anchors.verticalCenter: parent.verticalCenter
                    width: 40; height: 40
                    source: toast.modelData.image || Quickshell.iconPath(toast.modelData.appIcon || toast.modelData.desktopEntry, "dialog-information")
                }
                Column {
                    id: words
                    anchors { left: picture.right; leftMargin: 14; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                    spacing: 3
                    Label { width: parent.width; text: toast.modelData.summary; font.weight: Font.DemiBold; textFormat: Text.PlainText }
                    Label { width: parent.width; visible: !!text; text: toast.modelData.body; color: Theme.muted; wrapMode: Text.Wrap; maximumLineCount: 3; textFormat: Text.StyledText }
                }
            }
        }
    }
}
