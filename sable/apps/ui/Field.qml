import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A line to type in, with what it is for above it. Down and Enter move on
// to what follows, Up to what comes before.
FocusScope {
    id: field

    property real u: 1
    property string label
    property string hint
    property alias text: input.text
    property alias input: input
    property bool secret: false

    signal entered

    implicitHeight: 58 * u
    Accessible.role: Accessible.EditableText
    Accessible.name: label

    Text {
        x: 16 * field.u
        y: 6 * field.u
        text: field.label
        color: input.activeFocus ? Look.accent : Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 13 * field.u
    }
    TextInput {
        id: input

        objectName: "input"
        x: 16 * field.u
        y: 24 * field.u
        width: field.width - 2 * x
        height: 28 * field.u
        focus: true
        clip: true
        color: Look.ink
        selectionColor: Look.accent
        echoMode: field.secret ? TextInput.Password : TextInput.Normal
        font.family: Theme.fontFamily
        font.pixelSize: 18 * field.u
        KeyNavigation.priority: KeyNavigation.AfterItem
        Keys.onReturnPressed: field.entered()
        Keys.onEnterPressed: field.entered()

        Text {
            visible: input.text === "" && !input.preeditText
            text: field.hint
            color: Look.outline
            font: input.font
        }
    }
    MouseArea {
        anchors.fill: parent
        visible: !input.activeFocus
        onClicked: input.forceActiveFocus()
    }
    Rectangle {
        y: field.height - height
        width: parent.width
        height: input.activeFocus ? Math.max(2, 2 * field.u) : 1
        color: input.activeFocus ? Look.accent : Look.line
    }
}
