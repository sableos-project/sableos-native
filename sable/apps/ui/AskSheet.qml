import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import "Look.js" as Look

// Asks before something that cannot be taken back, from the foot of a page.
// The answer that changes nothing is the first, and what Back gives.
Item {
    id: sheet

    property real u: 1
    property string title
    property string text
    property string yes
    property bool open: false
    property bool yesLit: false
    property var _act: null
    property Item _before: null

    function ask(title, text, yes, act) {
        _before = Window.activeFocusItem;
        sheet.title = title;
        sheet.text = text;
        sheet.yes = yes;
        _act = act;
        yesLit = false;
        open = true;
        forceActiveFocus();
    }

    function answer(does) {
        const act = _act;
        open = false;
        _act = null;
        if (_before)
            _before.forceActiveFocus();
        _before = null;
        if (does)
            act();
    }

    anchors.fill: parent
    visible: open
    z: 110

    Keys.onPressed: event => {
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Up:
            yesLit = false;
            break;
        case Qt.Key_Right:
        case Qt.Key_Down:
            yesLit = true;
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            if (!event.isAutoRepeat)
                answer(yesLit);
            break;
        case Qt.Key_Escape:
        case Qt.Key_Back:
            answer(false);
        }
        event.accepted = true;
    }

    M.TrackpadSteps {
        active: sheet.open
    }
    MouseArea {
        anchors.fill: parent
        onClicked: sheet.answer(false)

        Rectangle {
            anchors.fill: parent
            color: Look.black
            opacity: 0.6
        }
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: words.height + answers.height + 32 * sheet.u
        color: Look.raised

        MouseArea {
            anchors.fill: parent
        }
        Rectangle {
            width: parent.width
            height: 1
            color: Look.outline
        }
        Column {
            id: words

            x: 20 * sheet.u
            y: 16 * sheet.u
            width: parent.width - 2 * x
            spacing: 6 * sheet.u

            Text {
                objectName: "askTitle"
                width: parent.width
                text: sheet.title
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 21 * sheet.u
                Accessible.role: Accessible.Heading
            }
            Text {
                objectName: "askText"
                width: parent.width
                visible: text !== ""
                text: sheet.text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * sheet.u
            }
        }
        Row {
            id: answers

            anchors.bottom: parent.bottom
            width: parent.width
            height: 50 * sheet.u

            Answer {
                objectName: "askNo"
                name: qsTr("Cancel")
                lit: !sheet.yesLit
                onClicked: sheet.answer(false)
            }
            Answer {
                objectName: "askYes"
                name: sheet.yes
                lit: sheet.yesLit
                color: Look.danger
                onClicked: sheet.answer(true)
            }
        }
    }

    component Answer: Rectangle {
        id: button

        property string name
        property bool lit: false

        signal clicked

        width: answers.width / 2
        height: answers.height
        color: Look.raised
        border.width: lit ? 2 * sheet.u : 0
        border.color: Look.accent

        Text {
            anchors.centerIn: parent
            text: button.name
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 17 * sheet.u
            font.weight: Font.DemiBold
        }
        MouseArea {
            anchors.fill: parent
            onClicked: button.clicked()
            Accessible.role: Accessible.Button
            Accessible.name: button.name
            Accessible.onPressAction: clicked(null)
        }
    }
}
