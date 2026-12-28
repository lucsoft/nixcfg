pragma Singleton
import QtQuick
import Quickshell

// The look of Liquid Greeter: Inter, off-white, no accent colour.
Singleton {
    readonly property string font: "Inter"
    readonly property color text: "#f4f4f4"
    readonly property color muted: "#b8f4f4f4"
    readonly property color hover: Qt.rgba(1, 1, 1, 0.13)
    readonly property color line: Qt.rgba(1, 1, 1, 0.16)
    // hyprglass puts glass wherever a layer's alpha is above its mask
    // threshold, so this fill is what marks a surface as glass.
    readonly property color glass: Qt.rgba(0.08, 0.08, 0.08, 0.22)
    readonly property color card: Qt.rgba(0.08, 0.08, 0.08, 0.26)
    readonly property color raised: Qt.rgba(0.36, 0.36, 0.36, 0.32)

    readonly property bool german: Qt.locale().name.startsWith("de")
    function tr(en: string, de: string): string { return german ? de : en }
}
