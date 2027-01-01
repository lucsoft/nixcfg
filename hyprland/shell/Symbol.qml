import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets

// A symbolic icon in the text colour.
Item {
    property string name
    property url source: Quickshell.iconPath(name)
    property int size: 16
    property color color: Theme.text

    implicitWidth: size
    implicitHeight: size

    IconImage {
        id: image
        anchors.fill: parent
        source: parent.source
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
