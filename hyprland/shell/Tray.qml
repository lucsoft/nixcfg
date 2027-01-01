import QtQuick
import Quickshell.Services.SystemTray
import Quickshell.Widgets

// The programs in the tray. A click opens their menu, as in GNOME: many,
// Steam for one, can do nothing else. A double click opens the program.
Row {
    id: root
    Repeater {
        model: SystemTray.items
        delegate: MouseArea {
            id: item
            required property var modelData
            readonly property bool current: Session.panel === "tray" && Session.tray === modelData
            function start(): void { Session.close(); modelData.activate(); }
            width: 32; height: 32
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onClicked: event => {
                if (event.button === Qt.MiddleButton || !modelData.hasMenu) start();
                else Session.menu(modelData, item.mapToItem(null, width / 2, 0).x);
            }
            onDoubleClicked: event => { if (event.button === Qt.LeftButton) start(); }
            Rectangle { anchors.fill: parent; radius: height / 2; color: item.containsMouse || item.current ? Theme.hover : "transparent" }
            IconImage { anchors.centerIn: parent; width: 16; height: 16; source: item.modelData.icon }
        }
    }
}
