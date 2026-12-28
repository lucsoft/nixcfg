import QtQuick

// A pane of glass that folds out under a control. Entries: { title, icon, detail, on, run }.
Glass {
    id: root
    property bool open: false
    property var entries: []
    property string empty: ""
    property real shown: open ? 1 : 0
    Behavior on shown { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

    height: (rows.height + 16) * shown
    radius: 28
    color: Theme.card
    visible: shown > 0
    opacity: shown
    clip: true

    Column {
        id: rows
        x: 8; y: 8
        width: parent.width - 16
        Label {
            visible: !root.entries.length
            height: 40
            x: 14
            verticalAlignment: Text.AlignVCenter
            text: root.empty
            color: Theme.muted
        }
        Repeater {
            model: root.entries
            delegate: MouseArea {
                id: row
                required property var modelData
                width: rows.width
                height: 40
                hoverEnabled: true
                onClicked: modelData.run()
                Rectangle { anchors.fill: parent; radius: 20; color: row.containsMouse ? Theme.hover : "transparent" }
                Symbol { id: glyph; anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter } name: row.modelData.icon }
                Label {
                    anchors { left: glyph.right; leftMargin: 12; right: state.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    text: row.modelData.title
                }
                Row {
                    id: state
                    anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 8
                    Label { visible: !!text; text: row.modelData.detail ?? ""; color: Theme.muted; font.pixelSize: 12 }
                    Symbol { visible: !!row.modelData.on; name: "object-select-symbolic" }
                }
            }
        }
    }
}
