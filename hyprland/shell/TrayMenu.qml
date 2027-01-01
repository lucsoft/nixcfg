import QtQuick
import Quickshell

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
                MenuEntry { visible: root.path.length > 0; inset: true; mark: "go-previous-symbolic"; text: root.path[root.path.length - 1]?.text ?? ""; onClicked: root.back() }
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
                            MenuEntry {
                                inset: root.marks || root.path.length > 0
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
