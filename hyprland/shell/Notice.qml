import QtQuick
import Quickshell
import Quickshell.Widgets

// What a notification says, for the popup and the control center.
Item {
    id: root
    required property var notification
    property string age: ""
    height: Math.max(72, words.height + 28)

    function find(name: string): string {
        return !name ? "" : name.startsWith("/") ? `file://${name}` : name.startsWith("file:") ? name : Quickshell.iconPath(name, true);
    }
    readonly property string icon: {
        if (!notification) return "";
        const { image, appIcon, desktopEntry, appName } = notification;
        const entry = Apps.forWindow(desktopEntry || appName);
        return image || find(appIcon) || (entry ? Apps.icon(entry) : "") || find(desktopEntry);
    }

    IconImage {
        id: picture
        x: 16; anchors.verticalCenter: parent.verticalCenter
        width: 40; height: 40
        source: root.icon
        visible: root.icon !== ""
    }
    Rectangle {
        anchors.fill: picture
        visible: root.icon === ""
        radius: 20
        color: Theme.hover
        Symbol { anchors.centerIn: parent; size: 18; name: "preferences-system-notifications-symbolic" }
    }
    Column {
        id: words
        anchors { left: picture.right; leftMargin: 14; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
        spacing: 3
        Item {
            width: parent.width
            height: title.height
            Label { id: title; width: parent.width - (when.text ? when.width + 10 : 0); text: root.notification?.summary ?? ""; font.weight: Font.DemiBold; textFormat: Text.PlainText }
            Label { id: when; anchors { right: parent.right; baseline: title.baseline } text: root.age; color: Theme.muted; font.pixelSize: 12 }
        }
        Label { width: parent.width; visible: !!text; text: root.notification?.body ?? ""; color: Theme.muted; wrapMode: Text.Wrap; maximumLineCount: 3; textFormat: Text.StyledText }
    }
}
