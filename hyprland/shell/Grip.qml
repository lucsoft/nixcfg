import QtQuick

// A picture of a window: click it, or drag it to another workspace.
MouseArea {
    id: root
    required property var toplevel
    required property var overview
    readonly property bool carried: overview.carried === toplevel
    property point start
    property bool dragged: false
    signal picked(int button)

    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
    onPressed: mouse => { start = Qt.point(mouse.x, mouse.y); dragged = false; }
    onPositionChanged: mouse => {
        if (!(pressedButtons & Qt.LeftButton)) return;
        if (!dragged && Math.hypot(mouse.x - start.x, mouse.y - start.y) > 8) {
            dragged = true;
            overview.lift(root, start);
        }
        if (dragged) overview.pointer = mapToItem(overview, mouse.x, mouse.y);
    }
    onReleased: if (dragged) overview.drop()
    onCanceled: if (dragged) overview.settle()
    onClicked: mouse => { if (!dragged) picked(mouse.button); }
}
