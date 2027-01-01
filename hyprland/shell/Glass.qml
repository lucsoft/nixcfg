import QtQuick

// A glass surface. hyprglass bends what is behind it, but its own edge light
// breaks off along straight edges, so that is drawn here.
Rectangle {
    id: root
    color: Theme.glass
    ShaderEffect {
        anchors.fill: parent
        readonly property real radius: Math.min(root.radius, width / 2, height / 2)
        readonly property real day: Theme.day
        readonly property size size: Qt.size(width, height)
        fragmentShader: Qt.resolvedUrl("rim.frag.qsb")
    }
}
