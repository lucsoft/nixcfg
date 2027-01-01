import QtQuick
import Quickshell.Widgets

// Every app in a paged grid.
Item {
    id: root
    readonly property int columns: 9
    readonly property int rows: 5
    readonly property var apps: Apps.search(field.text)
    readonly property int pages: Math.max(1, Math.ceil(apps.length / (columns * rows)))
    property int selected: 0

    function open(entry: var): void { Apps.launch(entry); Session.close(); }

    SearchField {
        id: field
        width: 420
        height: 46
        input.font.pixelSize: 17
        anchors { top: parent.top; topMargin: 84; horizontalCenter: parent.horizontalCenter }
        placeholder: Theme.tr("Search apps", "Apps suchen")
        onTextChanged: { root.selected = 0; list.currentIndex = 0; }
        onStep: by => root.selected = Math.max(0, Math.min(root.apps.length - 1, root.selected + by))
        onAccepted: if (root.apps[root.selected]) root.open(root.apps[root.selected])
        Component.onCompleted: input.forceActiveFocus()
    }

    ListView {
        id: list
        anchors { top: field.bottom; topMargin: 56; bottom: dots.top; bottomMargin: 20; horizontalCenter: parent.horizontalCenter }
        width: Math.min(parent.width - 200, 1900)
        orientation: ListView.Horizontal
        snapMode: ListView.SnapOneItem
        highlightRangeMode: ListView.StrictlyEnforceRange
        highlightMoveDuration: 320
        clip: true
        model: root.pages
        currentIndex: Math.floor(root.selected / (root.columns * root.rows))

        delegate: Grid {
            id: page
            required property int index
            width: list.width
            height: list.height
            columns: root.columns
            Repeater {
                model: root.apps.slice(page.index * root.columns * root.rows, (page.index + 1) * root.columns * root.rows)
                delegate: MouseArea {
                    id: cell
                    required property var modelData
                    required property int index
                    readonly property bool current: field.text && page.index * root.columns * root.rows + index === root.selected
                    width: page.width / root.columns
                    height: page.height / root.rows
                    hoverEnabled: true
                    onClicked: root.open(modelData)

                    Rectangle {
                        anchors { fill: icon; margins: -14 }
                        radius: 26
                        color: cell.current || cell.containsMouse ? Qt.alpha(Theme.bare, 0.13) : "transparent"
                    }
                    IconImage {
                        id: icon
                        width: Math.min(88, cell.height * 0.5); height: width
                        anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: -16 }
                        source: Apps.icon(cell.modelData)
                        scale: cell.pressed ? 0.92 : 1
                        Behavior on scale { NumberAnimation { duration: 90 } }
                    }
                    Label {
                        anchors { top: icon.bottom; topMargin: 14; horizontalCenter: parent.horizontalCenter }
                        width: Math.min(implicitWidth, cell.width - 20)
                        text: cell.modelData.name
                        color: Theme.bare
                        font.pixelSize: 15
                    }
                }
            }
        }
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: event => {
                const by = event.angleDelta.y < 0 ? 1 : -1;
                const page = Math.max(0, Math.min(root.pages - 1, list.currentIndex + by));
                root.selected = page * root.columns * root.rows;
            }
        }
    }

    Row {
        id: dots
        anchors { bottom: parent.bottom; bottomMargin: 52; horizontalCenter: parent.horizontalCenter }
        spacing: 10
        Repeater {
            model: root.pages > 1 ? root.pages : 0
            delegate: Rectangle {
                required property int index
                width: 8; height: 8; radius: 4
                color: index === list.currentIndex ? Theme.bare : Qt.alpha(Theme.bare, 0.35)
                MouseArea { anchors.fill: parent; anchors.margins: -6; onClicked: root.selected = parent.index * root.columns * root.rows }
            }
        }
    }
}
