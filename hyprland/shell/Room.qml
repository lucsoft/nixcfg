import QtQuick

// Whether there is room for something on the screen: no window is in its way.
// It is gone at once, but comes back only after a moment.
Item {
    id: root
    required property var monitor
    // Rectangles on that monitor.
    property list<rect> areas
    property bool free: false

    readonly property bool clear: {
        const boxes = Boxes.on(monitor);
        // The glass of the window controls reaches over a window's top edge.
        return !boxes.some(box => areas.some(area => box.x < area.x + area.width + 6 && area.x < box.x + box.width + 6
            && box.y - 20 < area.y + area.height && area.y < box.y + box.height + 6));
    }
    onClearChanged: if (clear) wait.restart(); else { wait.stop(); free = false; }
    Component.onCompleted: free = clear
    Timer { id: wait; interval: 180; onTriggered: root.free = true }
}
