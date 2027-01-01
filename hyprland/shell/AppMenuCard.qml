import QtQuick

// What drops down from AppMenuBar.qml. A submenu takes its place.
Item {
    id: root
    readonly property var entries: AppMenu.entries
    readonly property int sub: AppMenu.level.length
    readonly property bool inset: sub > 0 || entries.some(entry => entry.checked)
    function back(): void { AppMenu.level = AppMenu.level.slice(0, -1); }
    function move(by: int): void {
        for (let next = AppMenu.row + by, i = 0; i < entries.length; i++, next += by) {
            next = (next + entries.length) % entries.length;
            if (!entries[next].line && entries[next].enabled) { AppMenu.row = next; return; }
        }
    }

    focus: true
    Component.onCompleted: forceActiveFocus()
    Keys.onPressed: event => {
        event.accepted = true;
        const entry = entries[AppMenu.row];
        if (event.key === Qt.Key_Escape) sub ? back() : Session.closePanel();
        else if (event.key === Qt.Key_Left) sub ? back() : AppMenu.step(-1);
        else if (event.key === Qt.Key_Right) AppMenu.dropped && entry?.more ? AppMenu.choose(entry) : AppMenu.step(1);
        else if (!AppMenu.dropped && [Qt.Key_Down, Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) AppMenu.dropped = true;
        else if (event.key === Qt.Key_Down) move(1);
        else if (event.key === Qt.Key_Up) move(-1);
        else if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(event.key)) { if (entry) AppMenu.choose(entry); }
        else if (event.text.trim()) {
            const letter = event.text.toLowerCase();
            if (AppMenu.dropped) { const hit = entries.find(entry => entry.letter === letter && entry.enabled && !entry.line); if (hit) AppMenu.choose(hit); }
            else { const hit = AppMenu.menus.findIndex(menu => menu.letter === letter); if (hit >= 0) AppMenu.show(hit, true); }
        } else event.accepted = false;
    }

    Glass {
        id: card
        readonly property real wanted: { let most = 180; for (const row of rows.children) most = Math.max(most, row.wanted ?? 0); return Math.min(480, most); }
        visible: AppMenu.dropped && (root.entries.length > 0 || root.sub > 0)
        x: Math.max(14, Math.min(root.width - width - 14, AppMenu.cardX))
        y: AppMenu.cardY
        width: wanted + 16
        height: Math.min(rows.height + 16, root.height - y - 14)
        radius: 22
        color: Theme.card
        MouseArea { anchors.fill: parent }
        Flickable {
            id: view
            anchors { fill: parent; margins: 8 }
            contentHeight: rows.height
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            Column {
                id: rows
                width: parent.width
                MenuEntry { visible: root.sub > 0; inset: true; mark: "go-previous-symbolic"; text: AppMenu.level[root.sub - 1]?.text ?? ""; onClicked: root.back() }
                Repeater {
                    model: root.entries
                    delegate: Loader {
                        id: slot
                        required property var modelData
                        required property int index
                        readonly property bool current: AppMenu.row === index
                        readonly property real wanted: item?.wanted ?? 0
                        width: rows.width
                        onCurrentChanged: if (current) view.contentY = Math.max(Math.min(view.contentY, y), y + height - view.height)
                        sourceComponent: modelData.line ? line : entry
                        Component { id: line; Item { height: 11; Rectangle { anchors.centerIn: parent; width: parent.width - 24; height: 1; color: Theme.line } } }
                        Component {
                            id: entry
                            MenuEntry {
                                inset: root.inset
                                text: slot.modelData.text
                                enabled: slot.modelData.enabled
                                more: slot.modelData.more
                                mark: slot.modelData.checked ? "object-select-symbolic" : ""
                                keys: slot.modelData.keys
                                lit: slot.current
                                onEntered: AppMenu.row = slot.index
                                onExited: if (slot.current) AppMenu.row = -1
                                onClicked: AppMenu.choose(slot.modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
