import QtQuick

// Rows to pick from, at most eight in sight. Entries: { title, icon, detail, on, run }.
Flickable {
    id: root
    property var entries: []
    property string empty: ""

    implicitHeight: Math.min(rows.height, 8.5 * 40)
    contentHeight: rows.height
    interactive: contentHeight > height
    boundsBehavior: Flickable.StopAtBounds
    clip: true

    Column {
        id: rows
        width: parent.width
        Label {
            visible: !!text && !root.entries.length
            height: 40
            x: 14
            verticalAlignment: Text.AlignVCenter
            text: root.empty
            color: Theme.muted
        }
        Repeater {
            // Counted, so that a row survives its entry changing under a click.
            model: root.entries.length
            delegate: MouseArea {
                id: row
                required property int index
                readonly property var entry: root.entries[index] ?? {}
                width: rows.width
                height: 40
                hoverEnabled: true
                onClicked: entry.run()
                Rectangle { anchors.fill: parent; radius: 20; color: row.containsMouse ? Theme.hover : "transparent" }
                Symbol { id: glyph; anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter } name: row.entry.icon ?? "" }
                Label {
                    anchors { left: glyph.right; leftMargin: 12; right: state.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    text: row.entry.title ?? ""
                    textFormat: Text.PlainText
                }
                Row {
                    id: state
                    anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 8
                    Label { visible: !!text; text: row.entry.detail ?? ""; color: Theme.muted; font.pixelSize: 12 }
                    Symbol { visible: !!row.entry.on; name: "object-select-symbolic" }
                }
            }
        }
    }
}
