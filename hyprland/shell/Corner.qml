import QtQuick
import Quickshell
import Quickshell.Wayland

// The two upper corners, for the pointer: left the overview, right the menu
// bar. On the top layer, so a fullscreen window, and a game above all, covers
// them. Over an open overlay, though: covered by it, the corner would take the
// overlay closing for the pointer coming in, and open the next one.
PanelWindow {
    id: root
    required property var modelData
    property bool right: false

    screen: modelData
    WlrLayershell.namespace: "glass-corner"
    WlrLayershell.layer: Session.shown || Session.panelShown ? WlrLayer.Overlay : WlrLayer.Top
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; left: !root.right; right: root.right }
    // Inside the gap around the windows.
    implicitWidth: 8
    implicitHeight: 8
    color: "transparent"

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onContainsMouseChanged: {
            if (root.right) Session.peek(root.modelData, containsMouse);
            else if (containsMouse && !Session.shown && !Session.panelShown) Session.open("overview");
        }
        onClicked: Session.close()
    }
}
