pragma Singleton
import QtQuick
import Quickshell

// The look of Liquid Greeter: Inter, off-white, no accent colour. In the light
// style the ink turns dark and the glass bright.
Singleton {
    readonly property string font: "Inter"
    readonly property bool dark: Appearance.dark
    // 0 dark, 1 light, and in between on the way from one to the other.
    property real day: dark ? 0 : 1
    Behavior on day { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
    function mix(a: color, b: color): color {
        return Qt.rgba(a.r + (b.r - a.r) * day, a.g + (b.g - a.g) * day, a.b + (b.b - a.b) * day, a.a + (b.a - a.a) * day);
    }

    readonly property color text: mix("#f4f4f4", "#161616")
    readonly property color muted: mix("#b8f4f4f4", "#b0161616")
    // On the wallpaper instead of glass, where it is white in both.
    readonly property color bare: "#f4f4f4"
    // On a surface filled with the text colour.
    readonly property color inverse: mix("#1c1c1c", "#fafafa")
    readonly property color knob: mix("#f4f4f4", "#ffffff")
    readonly property color hover: mix(Qt.rgba(1, 1, 1, 0.13), Qt.rgba(0, 0, 0, 0.09))
    readonly property color line: mix(Qt.rgba(1, 1, 1, 0.16), Qt.rgba(0, 0, 0, 0.15))
    // hyprglass puts glass wherever a layer's alpha is above its mask
    // threshold, so this fill is what marks a surface as glass.
    readonly property color glass: mix(Qt.rgba(0.08, 0.08, 0.08, 0.22), Qt.rgba(1, 1, 1, 0.22))
    readonly property color card: mix(Qt.rgba(0.08, 0.08, 0.08, 0.26), Qt.rgba(1, 1, 1, 0.28))
    readonly property color raised: mix(Qt.rgba(0.36, 0.36, 0.36, 0.32), Qt.rgba(1, 1, 1, 0.52))

    readonly property bool german: Qt.locale().name.startsWith("de")
    function tr(en: string, de: string): string { return german ? de : en }
}
