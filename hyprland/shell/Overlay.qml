import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// The one surface that takes the keyboard, with whichever overlay is open.
PanelWindow {
    id: root
    required property var modelData
    readonly property var monitor: Hyprland.monitorFor(modelData)

    screen: modelData
    WlrLayershell.namespace: "glass-overlay"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    visible: Session.mode !== "" && monitor === Session.monitor

    MouseArea { anchors.fill: parent; onClicked: Session.close() }
    Loader {
        anchors.fill: parent
        active: root.visible
        focus: true
        sourceComponent: Session.mode === "launchpad" ? launchpad : Session.mode === "spotlight" ? spotlight : overview
    }
    Component { id: launchpad; Launchpad {} }
    Component { id: spotlight; Spotlight {} }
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
