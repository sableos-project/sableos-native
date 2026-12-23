import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A PIN to type on the number keys, no Alt needed, or on a pad on the
// screen; or a password in a line, with `digits` off. Enter gives it.
FocusScope {
    id: entry

    property real u: 1
    property string icon: "lock"
    property string title
    property string text
    property string refusal
    property bool digits: true
    property int least: 4
    property bool busy: false
    property string typed: ""
    // The refusal is of what was given last, not of what is typed now.
    property bool _answered: true

    signal entered(string secret)

    // The Q25's number legends: w e r, s d f, z x c and 0.
    function digit(event) {
        if (/^[0-9]$/.test(event.text))
            return event.text;
        const at = "0wersdfzxc".indexOf((event.text || " ").toLowerCase());
        return at > 0 ? String(at) : "";
    }

    function press(key) {
        if (busy)
            return;
        _answered = false;
        if (key === "delete")
            typed = typed.slice(0, -1);
        else if (key === "enter")
            give(typed);
        else if (typed.length < 16)
            typed += key;
    }

    function give(secret) {
        if (busy || secret.length < (digits ? least : 1))
            return;
        typed = "";
        line.text = "";
        _answered = true;
        entered(secret);
    }

    focus: true
    Keys.onPressed: event => {
        if (!digits)
            return;
        const d = digit(event);
        if (d !== "")
            press(d);
        else if (event.key === Qt.Key_Backspace)
            press("delete");
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Select)
            press("enter");
        else
            return;
        event.accepted = true;
    }

    Column {
        anchors {
            left: parent.left
            right: entry.digits ? pad.left : parent.right
            leftMargin: 20 * entry.u
            rightMargin: 16 * entry.u
            verticalCenter: parent.verticalCenter
        }
        spacing: 9 * entry.u

        SableIcon {
            name: entry.icon
            size: 34 * entry.u
            color: Look.accent
        }
        Text {
            width: parent.width
            wrapMode: Text.Wrap
            text: entry.title
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 20 * entry.u
        }
        Text {
            objectName: "pinText"
            width: parent.width
            wrapMode: Text.Wrap
            text: entry.busy ? qsTr("Checking") : (entry._answered && entry.refusal) || entry.text
            color: entry._answered && entry.refusal && !entry.busy ? Look.alert : Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 15 * entry.u
        }
        Row {
            objectName: "pinDots"
            visible: entry.digits
            height: 16 * entry.u
            spacing: 9 * entry.u

            Repeater {
                model: Math.max(entry.least, entry.typed.length)

                Rectangle {
                    required property int index

                    width: 12 * entry.u
                    height: width
                    radius: width / 2
                    color: index < entry.typed.length ? Look.ink : "transparent"
                    border.width: Math.max(1, 1.2 * entry.u)
                    border.color: index < entry.typed.length ? Look.ink : Look.muted
                }
            }
        }
        Field {
            id: line

            visible: !entry.digits
            focus: !entry.digits
            width: parent.width
            u: entry.u
            secret: true
            label: qsTr("Password")
            onEntered: entry.give(text)
        }
    }
    Grid {
        id: pad

        visible: entry.digits
        anchors.right: parent.right
        height: parent.height
        width: 180 * entry.u
        columns: 3

        Repeater {
            model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "delete", "0", "enter"]

            MouseArea {
                id: key

                required property string modelData

                objectName: "pad" + modelData
                width: pad.width / 3
                height: pad.height / 4
                onClicked: entry.press(modelData)
                Accessible.role: Accessible.Button
                Accessible.name: modelData
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    color: key.pressed ? Look.raised : Look.black
                    border.width: 1
                    border.color: Look.line
                }
                Text {
                    visible: key.modelData.length === 1
                    anchors.centerIn: parent
                    text: key.modelData
                    color: Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 25 * entry.u
                    font.weight: Font.Light
                }
                SableIcon {
                    visible: key.modelData.length > 1
                    anchors.centerIn: parent
                    name: key.modelData === "enter" ? "check" : "back"
                    size: 23 * entry.u
                    color: key.modelData === "enter" && entry.typed.length >= entry.least ? Look.accent : Look.muted
                }
            }
        }
    }
}
