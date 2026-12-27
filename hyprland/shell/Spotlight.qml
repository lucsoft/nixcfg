import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Widgets

// Apps, open windows, sums, session actions, and the web when nothing fits.
Item {
    id: root
    readonly property alias panel: panel
    property int selected: 0

    readonly property var actions: [
        { title: Theme.tr("Lock Screen", "Bildschirm sperren"), symbol: "system-lock-screen-symbolic", run: () => Session.run(["loginctl", "lock-session"]) },
        { title: Theme.tr("Log Out", "Abmelden"), symbol: "system-log-out-symbolic", run: () => Quickshell.execDetached(["uwsm", "stop"]) },
        { title: Theme.tr("Switch to GNOME", "Zu GNOME wechseln"), symbol: "system-switch-user-symbolic", run: () => Quickshell.execDetached(["switch-desktop"]) },
        { title: Theme.tr("Suspend", "Bereitschaft"), symbol: "weather-clear-night-symbolic", run: () => Quickshell.execDetached(["systemctl", "suspend"]) },
        { title: Theme.tr("Restart", "Neu starten"), symbol: "system-reboot-symbolic", run: () => Quickshell.execDetached(["systemctl", "reboot"]) },
        { title: Theme.tr("Power Off", "Ausschalten"), symbol: "system-shutdown-symbolic", run: () => Quickshell.execDetached(["systemctl", "poweroff"]) },
        { title: Theme.tr("Change Wallpaper", "Hintergrund wechseln"), symbol: "preferences-desktop-wallpaper-symbolic", run: () => Session.run(["wpebg-workshop"]) },
    ]

    // Digits and operators only, so nothing typed here can be a program.
    function sum(text: string): string {
        const source = text.replace(/^=/, "").replace(/,/g, ".").replace(/\^/g, "**").replace(/×/g, "*").replace(/÷/g, "/");
        if (!/^[\d\s.+\-*/%()]+$/.test(source) || !/\d\s*[+\-*/%]/.test(source)) return "";
        try {
            const value = Function(`return (${source})`)();
            return Number.isFinite(value) ? String(+value.toPrecision(12)).replace(".", Qt.locale().decimalPoint) : "";
        } catch (error) { return ""; }
    }

    readonly property var results: {
        const text = field.text.trim();
        if (!text) return [];
        const found = [], query = Apps.fold(text), answer = sum(text);
        if (answer)
            found.push({ title: answer, detail: Theme.tr("Copy result", "Ergebnis kopieren"), symbol: "accessories-calculator-symbolic",
                run: () => Quickshell.execDetached(["wl-copy", answer]) });
        for (const window of Hyprland.toplevels.values) {
            if (!window.wayland || Math.max(Apps.score(window.title, query), Apps.score(window.wayland.appId, query)) < 55) continue;
            const entry = Apps.forWindow(window.wayland.appId);
            found.push({ title: window.title, detail: Theme.tr("Open window", "Offenes Fenster"), icon: Apps.icon(entry), run: () => window.wayland.activate() });
        }
        for (const entry of Apps.search(text).slice(0, 6))
            found.push({ title: entry.name, detail: entry.genericName || entry.comment, icon: Apps.icon(entry), run: () => Apps.launch(entry) });
        for (const action of actions)
            if (Apps.score(action.title, query) >= 55) found.push(action);
        found.push({ title: text, detail: Theme.tr("Search the web", "Im Web suchen"), symbol: "web-browser-symbolic",
            run: () => Session.run(["xdg-open", "https://www.google.com/search?q=" + encodeURIComponent(text)]) });
        return found.slice(0, 8);
    }
    // Rows appearing under a resting pointer send a move as well.
    property point pointer: Qt.point(-1, -1)
    function hover(at: point, index: int): void {
        if (pointer.x >= 0 && at !== pointer) selected = index;
        pointer = at;
    }
    function accept(result: var): void { if (result) { Session.close(); result.run(); } }

    Item {
        id: panel
        width: 720
        height: card.y + (card.visible ? card.height : 0)
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.27)

        SearchField {
            id: field
            width: parent.width
            placeholder: Theme.tr("Search", "Suchen")
            text: Session.query
            onTextChanged: root.selected = 0
            onStep: by => root.selected = (root.selected + by + root.results.length) % Math.max(1, root.results.length)
            onAccepted: root.accept(root.results[root.selected])
            Component.onCompleted: { input.forceActiveFocus(); input.cursorPosition = text.length; }
        }
        Rectangle {
            id: card
            y: field.height + 12
            width: parent.width
            height: rows.height + 20
            visible: root.results.length > 0
            radius: 30
            color: Theme.card

            Column {
                id: rows
                x: 10; y: 10
                width: parent.width - 20
                Repeater {
                    model: root.results
                    delegate: Rectangle {
                        id: row
                        required property var modelData
                        required property int index
                        width: rows.width
                        height: 54
                        radius: 20
                        color: index === root.selected ? Theme.hover : "transparent"

                        IconImage { visible: !!row.modelData.icon; x: 14; anchors.verticalCenter: parent.verticalCenter; width: 32; height: 32; source: row.modelData.icon ?? "" }
                        Symbol { visible: !!row.modelData.symbol; x: 20; anchors.verticalCenter: parent.verticalCenter; size: 20; name: row.modelData.symbol ?? "image-missing" }
                        Label {
                            anchors { left: parent.left; leftMargin: 60; right: detail.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
                            text: row.modelData.title
                            font.pixelSize: 17
                        }
                        Label {
                            id: detail
                            anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                            width: Math.min(implicitWidth, 260)
                            text: row.modelData.detail ?? ""
                            color: Theme.muted
                        }
                        MouseArea { anchors.fill: parent; hoverEnabled: true; onPositionChanged: event => root.hover(mapToItem(root, event.x, event.y), row.index); onClicked: root.accept(row.modelData) }
                    }
                }
            }
        }
    }
}
