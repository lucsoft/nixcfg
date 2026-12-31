import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The one surface that takes the keyboard, with whichever overlay is open.
PanelWindow {
    id: root
    required property var modelData
    readonly property var monitor: Hyprland.monitorFor(modelData)
    // Exclusive takes the keyboard even from a game that holds the pointer, but
    // while it lasts Hyprland gives no window the focus, and on closing it goes
    // back to the old window and its workspace. So only for a moment.
    property bool held: true
    function hold(): void { held = true; release.restart(); }
    Timer { id: release; interval: 80; onTriggered: root.held = false }
    onVisibleChanged: hold()
    Connections { target: Session; function onModeChanged(): void { if (Session.mode) root.hold(); } }
    Connections {
        target: root.monitor
        function onActiveWorkspaceChanged(): void { if (Session.mode) root.hold(); }
    }

    // Moving the focused window away hands the keyboard to the next one.
    Connections {
        target: Hyprland
        function onRawEvent(event: HyprlandEvent): void {
            if (!Session.mode || event.name !== "movewindowv2") return;
            Hyprland.refreshToplevels();
            root.hold();
        }
    }

    screen: modelData
    WlrLayershell.namespace: "glass-overlay"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: !Session.mode ? WlrKeyboardFocus.None : held ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    visible: (Session.shown !== "" || Session.prepared) && monitor === Session.monitor
    mask: Session.mode ? null : nothing
    Region { id: nothing }

    MouseArea { anchors.fill: parent; onClicked: Session.close() }
    Loader {
        anchors.fill: parent
        active: root.visible
        focus: true
        sourceComponent: Session.shown === "launchpad" ? launchpad : Session.shown === "spotlight" ? spotlight : Session.shown === "control" ? control : Session.shown === "tray" ? tray : overview
        opacity: Session.shown === "overview" ? 1 : Session.prepared ? 0 : Session.progress
        scale: Session.shown === "launchpad" ? 1.08 - 0.08 * Session.progress : 1
    }
    Component { id: launchpad; Launchpad {} }
    Component { id: spotlight; Spotlight {} }
    Component { id: control; Control {} }
    Component { id: tray; TrayMenu {} }
    Component {
        id: overview
        Overview {
            monitor: root.monitor
            focus: true
            Component.onCompleted: forceActiveFocus()
            Keys.onEscapePressed: Session.close()
            // Typing in the overview searches, as it does in GNOME.
            Keys.onPressed: event => {
                if (event.text.trim() && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                    Session.open("spotlight", event.text);
                    event.accepted = true;
                }
            }
        }
    }
}
