import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets

// Workspaces on top, the windows of the current one in the middle, all live.
Item {
    id: root
    required property var monitor
    readonly property var workspace: monitor?.activeWorkspace
    readonly property var windows: workspace?.toplevels.values.filter(window => window.wayland) ?? []
    readonly property var spaces: Hyprland.workspaces.values
        .filter(space => space.id > 0 && space.monitor === monitor)
        .sort((a, b) => a.id - b.id)
    readonly property real aspect: width / Math.max(1, height)

    // Rows of equal height, each window at its own aspect ratio; the row count
    // that leaves the windows largest wins. Neighbours stay neighbours, so that
    // no window crosses another on its way.
    readonly property var layout: {
        const gap = 36, area = stage, best = { height: 0, boxes: [] };
        const ratio = i => {
            const size = windows[i].lastIpcObject?.size;
            return size && size[1] > 0 ? size[0] / size[1] : 16 / 10;
        };
        const middle = (i, axis) => {
            const info = windows[i].lastIpcObject;
            return info?.at && info?.size ? info.at[axis] + info.size[axis] / 2 : 0;
        };
        const byHeight = windows.map((_, i) => i).sort((a, b) => middle(a, 1) - middle(b, 1) || middle(a, 0) - middle(b, 0));
        for (let rows = 1; rows <= Math.min(3, windows.length); rows++) {
            const perRow = Math.ceil(windows.length / rows), lines = [];
            for (let i = 0; i < windows.length; i += perRow)
                lines.push(byHeight.slice(i, i + perRow).sort((a, b) => middle(a, 0) - middle(b, 0)));
            let height = (area.height - gap * (lines.length - 1)) / lines.length;
            for (const line of lines)
                height = Math.min(height, (area.width - gap * (line.length - 1)) / line.reduce((sum, i) => sum + ratio(i), 0));
            height = Math.min(height, area.height * 0.8);
            if (height <= best.height) continue;
            best.height = height;
            best.boxes = [];
            const top = (area.height - height * lines.length - gap * (lines.length - 1)) / 2;
            lines.forEach((line, row) => {
                let x = (area.width - line.reduce((sum, i) => sum + ratio(i) * height, 0) - gap * (line.length - 1)) / 2;
                for (const i of line) {
                    const r = ratio(i);
                    const box = { x, y: top + row * (height + gap), width: r * height, height };
                    // Never larger than the window is.
                    const real = windows[i].lastIpcObject?.size?.[1] ?? height;
                    const shrink = Math.min(1, real / height);
                    best.boxes[i] = {
                        x: box.x + box.width * (1 - shrink) / 2, y: box.y + height * (1 - shrink) / 2,
                        width: box.width * shrink, height: height * shrink,
                    };
                    x += r * height + gap;
                }
            });
        }
        return best.boxes;
    }

    // The window being dragged. It hangs on the pointer as a small picture, and
    // flies from there to wherever its workspace shows it.
    property var carried: null
    property point pointer
    property point grab
    property rect home
    property real lifted: 0
    Behavior on lifted { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    onLiftedChanged: if (lifted === 0) carried = null
    readonly property var target: carried && !landing.running && lifted > 0 ? targetAt(pointer) : null

    function targetAt(at: point): var {
        for (let i = 0; i < spaceTiles.count; i++) {
            const tile = spaceTiles.itemAt(i);
            if (tile?.contains(tile.mapFromItem(root, at))) return tile.modelData;
        }
        if (plus.contains(plus.mapFromItem(root, at))) return plus;
        return at.y > stage.y ? workspace : null;
    }
    function lift(item: Item, at: point): void {
        landing.stop();
        home = item.mapToItem(root, 0, 0, item.width, item.height);
        grab = Qt.point(at.x / item.width, at.y / item.height);
        carried = item.toplevel;
        lifted = 1;
    }
    function drop(): void {
        const to = target;
        if (!to || to === carried.workspace) { settle(); return; }
        const name = to === plus ? '"emptynm"' : to.id;
        Session.dispatch(`hl.dsp.window.move({ workspace = ${name}, follow = false, window = "address:0x${carried.address}" })`);
        landing.start();
    }
    function settle(): void {
        const items = [];
        for (let i = 0; i < tiles.count; i++) items.push(tiles.itemAt(i));
        for (let i = 0; i < spaceTiles.count; i++) items.push(...spaceTiles.itemAt(i).grips());
        const item = items.find(item => item?.toplevel === carried);
        if (item) home = item.mapToItem(root, 0, 0, item.width, item.height);
        lifted = 0;
    }
    // Hyprland needs a moment to move the window and tell its new place.
    Timer { id: landing; interval: 120; onTriggered: root.settle() }

    function mix(from: real, to: real): real { return from + (to - from) * Session.progress; }

    Row {
        id: strip
        anchors { top: parent.top; topMargin: 72; horizontalCenter: parent.horizontalCenter }
        transform: Translate { y: root.mix(-220, 0) }
        spacing: 16
        Repeater {
            id: spaceTiles
            model: ScriptModel { values: root.spaces }
            delegate: Rectangle {
                id: tile
                required property var modelData
                readonly property bool current: modelData === root.workspace
                readonly property real factor: height / Math.max(1, root.height)
                height: 128
                width: height * root.aspect
                radius: 16
                color: Theme.glass
                border { width: aimed ? 3 : current ? 2 : 0; color: Qt.rgba(1, 1, 1, aimed ? 1 : 0.75) }
                readonly property bool aimed: root.target === modelData && root.carried.workspace !== modelData
                function pick(): void { if (current) Session.close(); else modelData.activate(); }
                function grips(): var { return Array.from({ length: previews.count }, (_, i) => previews.itemAt(i)?.grip); }

                MouseArea { anchors.fill: parent; onClicked: tile.pick() }
                Repeater {
                    id: previews
                    model: ScriptModel { values: tile.modelData.toplevels.values.filter(window => window.wayland) }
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
                        opacity: grip.carried ? 0 : 1
                        readonly property alias grip: grip
                        Picture { anchors.fill: parent; source: preview.modelData.wayland }
                        Grip { id: grip; anchors.fill: parent; toplevel: preview.modelData; overview: root; onPicked: tile.pick() }
                    }
                }
            }
        }
        Rectangle {
            id: plus
            width: 56; height: 128; radius: 16
            color: Theme.glass
            border { width: root.target === plus ? 3 : 0; color: "white" }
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
            id: tiles
            model: ScriptModel { values: root.windows }
            delegate: Grip {
                id: window
                required property var modelData
                toplevel: modelData
                overview: root
                opacity: carried ? 0 : 1
                readonly property var box: root.layout[root.windows.indexOf(modelData)] ?? { x: 0, y: 0, width: 0, height: 0 }
                readonly property var info: modelData.lastIpcObject
                // Where the window really is, seen from the stage.
                readonly property var from: info?.at && info?.size ? {
                    x: info.at[0] - (root.monitor?.x ?? 0) - stage.x, y: info.at[1] - (root.monitor?.y ?? 0) - stage.y,
                    width: info.size[0], height: info.size[1],
                } : box
                x: root.mix(from.x, box.x); y: root.mix(from.y, box.y)
                width: root.mix(from.width, box.width); height: root.mix(from.height, box.height)
                // The others close the gap when one is dragged away.
                Behavior on x { enabled: Session.progress === 1; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on y { enabled: Session.progress === 1; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on width { enabled: Session.progress === 1; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on height { enabled: Session.progress === 1; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                z: (info?.floating ? 1000 : 0) - (info?.focusHistoryID ?? 0)
                hoverEnabled: true
                onPicked: button => {
                    if (button === Qt.MiddleButton) { modelData.wayland.close(); return; }
                    modelData.wayland.activate();
                    Session.close();
                }

                ClippingRectangle {
                    anchors.fill: parent
                    radius: 14
                    color: "transparent"
                    Picture { id: picture; anchors.fill: parent; source: window.modelData.wayland; onHasContentChanged: root.check() }
                }
                readonly property bool drawn: picture.hasContent
                Rectangle {
                    anchors { fill: parent; margins: -3 }
                    radius: 17
                    color: "transparent"
                    border { width: 3; color: Qt.rgba(1, 1, 1, window.containsMouse ? 0.8 : 0) }
                    Behavior on border.color { ColorAnimation { duration: 120 } }
                }
                Row {
                    anchors { top: parent.bottom; topMargin: 12; horizontalCenter: parent.horizontalCenter }
                    opacity: Session.progress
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

    function check(): void {
        for (let i = 0; i < tiles.count; i++)
            if (!tiles.itemAt(i)?.drawn) return;
        Session.ready = true;
    }
    Component.onCompleted: check()

    ClippingRectangle {
        id: ghost
        readonly property var size: root.carried?.lastIpcObject?.size ?? [0, 0]
        property real factor: root.pointer.y < strip.y + strip.height ? 128 / Math.max(1, root.height) : 0.22
        Behavior on factor { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        function blend(from: real, to: real): real { return from + (to - from) * root.lifted; }
        visible: root.carried !== null
        width: blend(root.home.width, size[0] * factor)
        height: blend(root.home.height, size[1] * factor)
        x: blend(root.home.x, root.pointer.x - root.grab.x * size[0] * factor)
        y: blend(root.home.y, root.pointer.y - root.grab.y * size[1] * factor)
        z: 1
        radius: 8
        color: "transparent"
        Picture { anchors.fill: parent; source: root.carried?.wayland ?? null }
    }

    Dock { transform: Translate { y: root.mix(140, 0) } anchors { bottom: parent.bottom; bottomMargin: 26; horizontalCenter: parent.horizontalCenter } }
}
