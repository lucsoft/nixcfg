import QtQuick
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets

// Workspaces on top, the windows of the current one in the middle, all live.
Item {
    id: root
    required property var monitor
    readonly property var workspace: monitor?.activeWorkspace
    readonly property var windows: workspace?.toplevels.values.filter(window => window.wayland) ?? []
    readonly property var spaces: Hyprland.workspaces.values.filter(space => space.id > 0)
        .filter(space => space.id > 0 && space.monitor === monitor)
        .sort((a, b) => a.id - b.id)
    readonly property real aspect: width / Math.max(1, height)

    // Rows of equal height, each window at its own aspect ratio; the row count
    // that leaves the windows largest wins.
    readonly property var layout: {
        const gap = 36, area = stage, best = { height: 0, boxes: [] };
        const ratio = window => {
            const size = window.lastIpcObject?.size;
            return size && size[1] > 0 ? size[0] / size[1] : 16 / 10;
        };
        for (let rows = 1; rows <= Math.min(3, windows.length); rows++) {
            const perRow = Math.ceil(windows.length / rows), lines = [];
            for (let i = 0; i < windows.length; i += perRow)
                lines.push(windows.slice(i, i + perRow).map(ratio));
            let height = (area.height - gap * (lines.length - 1)) / lines.length;
            for (const line of lines)
                height = Math.min(height, (area.width - gap * (line.length - 1)) / line.reduce((sum, r) => sum + r, 0));
            height = Math.min(height, area.height * 0.8);
            if (height <= best.height) continue;
            best.height = height;
            best.boxes = [];
            const top = (area.height - height * lines.length - gap * (lines.length - 1)) / 2;
            lines.forEach((line, row) => {
                let x = (area.width - line.reduce((sum, r) => sum + r * height, 0) - gap * (line.length - 1)) / 2;
                for (const r of line) {
                    best.boxes.push({ x, y: top + row * (height + gap), width: r * height, height });
                    x += r * height + gap;
                }
            });
        }
        return best.boxes;
    }

    Row {
        id: strip
        anchors { top: parent.top; topMargin: 72; horizontalCenter: parent.horizontalCenter }
        spacing: 16
        Repeater {
            model: root.spaces
            delegate: Rectangle {
                id: tile
                required property var modelData
                readonly property bool current: modelData === root.workspace
                readonly property real factor: height / Math.max(1, root.height)
                height: 128
                width: height * root.aspect
                radius: 16
                color: Theme.glass
                border { width: current ? 2 : 0; color: Qt.rgba(1, 1, 1, 0.75) }

                Repeater {
                    model: tile.modelData.toplevels.values.filter(window => window.wayland)
                    delegate: ClippingRectangle {
                        id: preview
                        required property var modelData
                        readonly property var at: modelData.lastIpcObject?.at ?? [0, 0]
                        readonly property var size: modelData.lastIpcObject?.size ?? [0, 0]
                        x: 6 + (at[0] - (root.monitor?.x ?? 0)) * tile.factor * 0.965
                        y: 5 + (at[1] - (root.monitor?.y ?? 0)) * tile.factor * 0.92
                        width: size[0] * tile.factor * 0.965
                        height: size[1] * tile.factor * 0.92
                        radius: 5
                        color: "transparent"
                        ScreencopyView { anchors.fill: parent; captureSource: preview.modelData.wayland; live: true }
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: { tile.modelData.activate(); if (tile.current) Session.close(); } }
            }
        }
        Rectangle {
            width: 56; height: 128; radius: 16
            color: Theme.glass
            Symbol { anchors.centerIn: parent; name: "list-add-symbolic"; size: 18 }
            MouseArea {
                anchors.fill: parent
                onClicked: { Session.dispatch('hl.dsp.focus({ workspace = "emptynm" })'); Session.close(); }
            }
        }
    }

    Item {
        id: stage
        anchors { top: strip.bottom; topMargin: 48; bottom: parent.bottom; bottomMargin: 156; left: parent.left; right: parent.right; margins: 120 }

        Repeater {
            model: root.windows
            delegate: MouseArea {
                id: window
                required property var modelData
                required property int index
                readonly property var box: root.layout[index] ?? { x: 0, y: 0, width: 0, height: 0 }
                x: box.x; y: box.y; width: box.width; height: box.height
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                onClicked: event => {
                    if (event.button === Qt.MiddleButton) { modelData.wayland.close(); return; }
                    modelData.wayland.activate();
                    Session.close();
                }

                ClippingRectangle {
                    anchors.fill: parent
                    radius: 14
                    color: "transparent"
                    ScreencopyView { anchors.fill: parent; captureSource: window.modelData.wayland; live: true }
                }
                Rectangle {
                    anchors { fill: parent; margins: -3 }
                    radius: 17
                    color: "transparent"
                    border { width: 3; color: Qt.rgba(1, 1, 1, window.containsMouse ? 0.8 : 0) }
                    Behavior on border.color { ColorAnimation { duration: 120 } }
                }
                Row {
                    anchors { top: parent.bottom; topMargin: 12; horizontalCenter: parent.horizontalCenter }
                    spacing: 8
                    IconImage { width: 20; height: 20; source: Apps.icon(Apps.forWindow(window.modelData.wayland.appId)) }
                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, window.width - 60)
                        text: window.modelData.title
                    }
                }
            }
        }
    }

    Dock { anchors { bottom: parent.bottom; bottomMargin: 26; horizontalCenter: parent.horizontalCenter } }
}
