import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A list page's search line, there once a letter is typed. Holding a letter
// that is all there is of the search says so with `held`, for speed dial.
Rectangle {
    id: bar

    property real u: 1
    property alias text: field.text
    property string prompt
    readonly property bool shown: field.activeFocus || field.text !== ""

    signal held(string letter)
    // Down or Enter: into the list. Back: out of the search.
    signal entered
    signal closed

    function start(text) {
        field.forceActiveFocus();
        field.text += text;
    }

    function clear() {
        field.text = "";
        field.focus = false;
    }

    // A letter is held: true if it was the only one typed.
    function hold(event) {
        if (!event.isAutoRepeat || !/^[a-z]$/i.test(event.text))
            return false;
        if (field.text.toLowerCase() === event.text.toLowerCase()) {
            clear();
            bar.held(event.text.toLowerCase());
        }
        return true;
    }

    height: shown ? 38 * u : 0
    clip: true
    color: Look.raised

    SableIcon {
        x: 16 * bar.u
        anchors.verticalCenter: parent.verticalCenter
        name: "search"
        size: 20 * bar.u
        color: Look.muted
    }
    TextInput {
        id: field

        objectName: "search"
        anchors {
            left: parent.left
            leftMargin: 44 * bar.u
            right: parent.right
            rightMargin: 16 * bar.u
            verticalCenter: parent.verticalCenter
        }
        color: Look.ink
        selectionColor: Look.accent
        clip: true
        inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
        font.family: Theme.fontFamily
        font.pixelSize: 17 * bar.u
        Accessible.role: Accessible.EditableText
        Accessible.name: bar.prompt
        Keys.onPressed: event => {
            if (bar.hold(event)) {
                event.accepted = true;
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                bar.entered();
            } else if (event.key === Qt.Key_Escape || event.key === Qt.Key_Back || (event.key === Qt.Key_Backspace && text === "")) {
                event.accepted = true;
                bar.clear();
                bar.closed();
            }
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: field.text === ""
            text: bar.prompt
            color: Look.muted
            font: field.font
        }
    }
}
