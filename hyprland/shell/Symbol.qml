import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets

// A symbolic icon in the text colour.
Item {
    property string name
    property int size: 16
    property color color: Theme.text

    implicitWidth: size
    implicitHeight: size

    IconImage {
        id: image
        anchors.fill: parent
        source: Quickshell.iconPath(parent.name)
        visible: false
    }
    MultiEffect {
        anchors.fill: image
        source: image
        brightness: 1
        colorization: 1
        colorizationColor: parent.color
    }
}
