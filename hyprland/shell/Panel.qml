import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// What drops down from the menu bar: the control center and the menus. A
// surface of its own, so that it opens over the overview and leaves it open.
PanelWindow {
    id: root
    required property var modelData
    // Exclusive only for a moment; see Overlay.qml.
    property bool held: true
    function hold(): void { held = true; release.restart(); }
    Timer { id: release; interval: 80; onTriggered: root.held = false }
    Connections { target: Session; function onPanelChanged(): void { if (Session.panel) root.hold(); } }
    onVisibleChanged: hold()

    screen: modelData
    WlrLayershell.namespace: "glass-panel"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: !Session.panel ? WlrKeyboardFocus.None : held ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    visible: Session.panelShown !== "" && Hyprland.monitorFor(modelData) === Session.monitor
    mask: Session.panel ? null : nothing
    Region { id: nothing }

    MouseArea { anchors.fill: parent; onClicked: Session.closePanel() }
    Loader {
        anchors.fill: parent
        active: root.visible
        focus: true
        opacity: Session.panelProgress
        sourceComponent: Session.panelShown === "control" ? control : Session.panelShown === "tray" ? tray : Session.panelShown === "app" ? app : Session.panelShown === "sound" ? sound : wifi
    }
    Component { id: control; Control {} }
    Component { id: tray; TrayMenu {} }
    Component { id: app; AppMenuCard {} }
    Component { id: wifi; Menu { kind: "wifi" } }
    Component { id: sound; Menu { kind: "sound" } }

    component Menu: Item {
        id: menu
        property alias kind: details.kind
        focus: true
        Component.onCompleted: forceActiveFocus()
        Keys.onEscapePressed: Session.closePanel()
        Details {
            id: details
            width: 320
            x: Math.max(14, Math.min(menu.width - width - 14, Session.panelX - width / 2))
            y: 62 - 10 * (1 - Session.panelProgress)
        }
    }
}
