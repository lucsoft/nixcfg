import QtQuick
import Quickshell
import Quickshell.Widgets

// The menu of a tray program, under its icon. A submenu takes its place.
Item {
    id: root
    property var path: []
    readonly property var entries: opener.children?.values ?? []
    readonly property bool marks: entries.some(entry => entry.buttonType !== QsMenuButtonType.None || entry.icon)
    function back(): void { path = path.slice(0, -1); }

    focus: true
    Component.onCompleted: forceActiveFocus()
    Keys.onEscapePressed: path.length ? back() : Session.closePanel()
    Connections { target: Session; function onTrayChanged(): void { root.path = []; } }

    // Every level stays open, or the program may take its submenu back.
    Instantiator { model: root.path; delegate: QsMenuOpener { required property var modelData; menu: modelData } }
    QsMenuOpener { id: top; menu: Session.tray?.menu ?? null }
    QsMenuOpener { id: opener; menu: root.path.length ? root.path[root.path.length - 1] : top.menu }

    component Entry: MouseArea {
        id: entry
        property string text
        property string mark
        property string picture
        property bool more: false
        width: parent.width
        height: 34
        hoverEnabled: true
        opacity: enabled ? 1 : 0.4
        readonly property real wanted: label.implicitWidth + label.x + (more ? 40 : 18)
        Rectangle { anchors.fill: parent; radius: 14; color: entry.containsMouse && entry.enabled ? Theme.hover : "transparent" }
        Symbol { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 14; visible: !!entry.mark; name: entry.mark }
        IconImage { x: 11; anchors.verticalCenter: parent.verticalCenter; width: 16; height: 16; visible: !entry.mark && !!entry.picture; source: entry.picture }
        Label {
            id: label
            x: root.marks || root.path.length ? 36 : 14
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width - x - (entry.more ? 34 : 12))
            text: entry.text
            textFormat: Text.PlainText
        }
        Symbol { anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } size: 12; visible: entry.more; name: "go-next-symbolic" }
    }

    Glass {
        id: card
        readonly property real wanted: { let most = 180; for (const row of rows.children) most = Math.max(most, row.wanted ?? 0); return Math.min(420, most); }
        x: Math.max(14, Math.min(root.width - width - 14, Session.panelX - width / 2))
        y: 62
        width: wanted + 16
        height: Math.min(rows.height + 16, root.height - y - 14)
        radius: 22
        color: Theme.card
        MouseArea { anchors.fill: parent }
        Flickable {
            anchors { fill: parent; margins: 8 }
            contentHeight: rows.height
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Column {
                id: rows
                width: parent.width
                Entry { visible: root.path.length > 0; mark: "go-previous-symbolic"; text: root.path[root.path.length - 1]?.text ?? ""; onClicked: root.back() }
                Label { visible: !root.entries.length; height: 34; x: 14; verticalAlignment: Text.AlignVCenter; color: Theme.muted; text: Theme.tr("No menu", "Kein Menü") }
                Repeater {
                    model: root.entries
                    delegate: Loader {
                        id: slot
                        required property var modelData
                        readonly property real wanted: item?.wanted ?? 0
                        width: rows.width
                        sourceComponent: modelData.isSeparator ? line : entry
                        Component { id: line; Item { height: 11; Rectangle { anchors.centerIn: parent; width: parent.width - 24; height: 1; color: Theme.line } } }
                        Component {
                            id: entry
                            Entry {
                                text: slot.modelData.text
                                enabled: slot.modelData.enabled
                                more: slot.modelData.hasChildren
                                mark: slot.modelData.checkState === Qt.Checked ? "object-select-symbolic" : ""
                                picture: slot.modelData.icon
                                onClicked: {
                                    if (more) { root.path = [...root.path, slot.modelData]; return; }
                                    slot.modelData.triggered();
                                    Session.closePanel();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
