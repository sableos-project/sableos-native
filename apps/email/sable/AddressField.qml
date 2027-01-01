import QtQuick
import Sailfish.Silica 1.0
import "ui/Look.js" as Look

// One line of a message's head: what it is, then what is typed. Red under
// something that is no address, once one has left the field.
FocusScope {
    id: field

    property real u: 1
    property string label
    property string wrong
    property alias text: input.text
    readonly property bool bad: wrong !== "" && !input.activeFocus

    height: 40 * u
    Accessible.role: Accessible.EditableText
    Accessible.name: label

    Text {
        id: name

        x: 16 * field.u
        anchors.verticalCenter: parent.verticalCenter
        width: 58 * field.u
        text: field.label
        color: input.activeFocus ? Look.accent : Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 15 * field.u
    }
    TextInput {
        id: input

        objectName: "input"
        anchors {
            left: name.right
            right: parent.right
            rightMargin: 16 * field.u
            verticalCenter: parent.verticalCenter
        }
        focus: true
        clip: true
        color: field.bad ? Look.alert : Look.ink
        selectionColor: Look.accent
        inputMethodHints: field.label === qsTr("Subject") ? Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase : Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        font.family: Theme.fontFamily
        font.pixelSize: 17 * field.u
        // Its start is what says whom it is for.
        onActiveFocusChanged: cursorPosition = activeFocus ? length : 0
        Keys.onReturnPressed: event => {
            if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.GroupSwitchModifier))
                event.accepted = false;
            else if (field.KeyNavigation.down)
                field.KeyNavigation.down.forceActiveFocus();
        }
    }
    MouseArea {
        anchors.fill: parent
        visible: !input.activeFocus
        onClicked: input.forceActiveFocus()
    }
    Rectangle {
        y: field.height - 1
        width: parent.width
        height: 1
        color: field.bad ? Look.alert : input.activeFocus ? Look.accent : Look.line
    }
}
