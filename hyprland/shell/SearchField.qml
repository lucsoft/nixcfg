import QtQuick

// The greeter's password field, looking for something else.
Rectangle {
    id: root
    property alias text: input.text
    property alias input: input
    property string placeholder: Theme.tr("Search", "Suchen")
    signal accepted
    signal step(int by)

    height: 58
    radius: height / 2
    color: Theme.glass

    Symbol { id: glyph; anchors { left: parent.left; leftMargin: 22; verticalCenter: parent.verticalCenter } name: "system-search-symbolic"; size: 20 }
    TextInput {
        id: input
        anchors { left: glyph.right; leftMargin: 14; right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
        color: Theme.text
        font { family: Theme.font; pixelSize: 22 }
        clip: true
        focus: true
        selectionColor: Qt.rgba(1, 1, 1, 0.3)
        onAccepted: root.accepted()
        Keys.onUpPressed: root.step(-1)
        Keys.onDownPressed: root.step(1)
        Keys.onTabPressed: root.step(1)
        Keys.onEscapePressed: text ? text = "" : Session.close()
    }
    // Beside the input, not inside it: its clip cuts the descenders off.
    Label {
        anchors { left: input.left; verticalCenter: input.verticalCenter }
        visible: !input.text
        text: root.placeholder
        color: Qt.rgba(1, 1, 1, 0.62)
        font.pixelSize: 22
    }
}
