import QtQuick
import Sailfish.Silica 1.0
import "People.js" as People
import "ui"
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed

// Asks for one number: the voicemail's, one to block, or how a range of them
// starts, to block or to call with one SIM. Enter saves it, Back leaves it.
SablePage {
    id: page

    property var desk
    property string purpose // "voicemail", "block", "range" or "start"
    // For "start": takes what was typed.
    property var took: null
    readonly property bool ready: field.text.trim() === "" ? purpose === "voicemail" : /\d/.test(field.text)

    function save() {
        if (!ready)
            return;
        const text = field.text.trim();
        switch (purpose) {
        case "voicemail":
            desk.voicemailStore.value = text;
            break;
        case "block":
            desk.rules.block(text);
            break;
        case "range":
            desk.rules.blockRange(text);
            break;
        case "start":
            pageStack.pop();
            took(text);
            return;
        }
        pageStack.pop();
    }

    objectName: "numberDialog"
    onStatusChanged: if (status === PageStatus.Active)
        field.forceActiveFocus()

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.purpose === "start" ? qsTr("Numbers that start with") : page.purpose === "voicemail" ? qsTr("Voicemail number") : page.purpose === "block" ? qsTr("Block a number") : qsTr("Block a range")
    }
    Text {
        id: words

        anchors.top: title.bottom
        anchors.topMargin: 14 * page.u
        x: 16 * page.u
        width: parent.width - 2 * x
        wrapMode: Text.Wrap
        text: page.purpose === "start" ? qsTr("Such as +44, or 0800. The longest start that fits a number counts.") : page.purpose === "voicemail" ? qsTr("Your carrier says which number it is. Hold 1 on the dial pad to call it.") : page.purpose === "block" ? qsTr("Its calls do not ring, and its texts come without a notification.") : qsTr("Every number that starts with these digits, such as +1 800, but none of your contacts.")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 15 * page.u
    }
    Rectangle {
        anchors.fill: field
        anchors.margins: -10 * page.u
        color: Look.raised
        border.width: field.activeFocus ? 2 : 1
        border.color: field.activeFocus ? Look.accent : Look.outline
    }
    TextInput {
        id: field

        objectName: "numberField"
        anchors.top: words.bottom
        anchors.topMargin: 24 * page.u
        x: 26 * page.u
        width: parent.width - 2 * x
        text: page.purpose === "voicemail" && page.desk ? page.desk.voicemail : ""
        color: Look.ink
        selectionColor: Look.accent
        inputMethodHints: Qt.ImhDialableCharactersOnly
        font.family: Theme.fontFamily
        font.pixelSize: 22 * page.u
        Accessible.role: Accessible.EditableText
        Accessible.name: title.title
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                page.save();
                event.accepted = true;
                return;
            }
            // The keyboard's digits without Alt, as on the dial pad.
            const sign = event.modifiers & Qt.ControlModifier ? "" : Printed.dialKey(event.text);
            if (sign !== "" && !event.isAutoRepeat)
                insert(cursorPosition, sign);
            event.accepted = sign !== "" || /^[a-z]$/i.test(event.text);
        }
    }
    ActionBar {
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "save",
                icon: page.purpose === "start" ? "check" : page.purpose === "voicemail" ? "voicemail" : "block",
                name: page.purpose === "start" ? qsTr("Next") : page.purpose === "voicemail" ? qsTr("Save") : qsTr("Block"),
                off: !page.ready
            }
        ]
        onPicked: page.save()
    }
}
