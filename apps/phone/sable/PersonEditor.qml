pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "People.js" as People
import "ui"
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed

// A new contact, or one being changed. Enter goes to the next field and
// saves from the last; there is always an empty field for one more number.
SablePage {
    id: page

    property var desk
    property var contact: null
    property string number
    property var lines: []
    // Counts edits, for what depends on a line's text.
    property int _edits: 0
    readonly property bool ready: {
        _edits;
        return lines.some(l => l.kind === "name" && l.value.trim() !== "") && lines.some(l => l.kind === "phone" && /\d/.test(l.value));
    }

    objectName: "personEditor"

    readonly property var _kinds: ({
            phone: ["mobile", "home", "work", "other"],
            email: ["home", "work", "other"]
        })

    Component.onCompleted: {
        const line = (kind, value, type) => ({
                    kind: kind,
                    value: value || "",
                    type: type || ""
                });
        const phones = contact ? People.numbers(contact) : [];
        const emails = contact ? People.emails(contact) : [];
        lines = [line("name", contact ? contact.name : "")].concat(phones.map(p => line("phone", p.value, p.type)), [line("phone", number, "mobile")], emails.map(e => line("email", e.value, e.type)), [line("email", "", "home"), line("note", contact ? contact.note : "")]);
    }
    onStatusChanged: if (status === PageStatus.Active && fields.count > 0)
        fields.itemAt(0).edit()

    // One more empty field once the last of its kind is typed in.
    function _grow(index) {
        const kind = lines[index].kind;
        if (kind !== "phone" && kind !== "email")
            return;
        const last = lines.map(l => l.kind).lastIndexOf(kind);
        if (lines[last].value.trim() === "")
            return;
        const next = lines.slice();
        next.splice(last + 1, 0, {
            kind: kind,
            value: "",
            type: _kinds[kind][0]
        });
        lines = next;
        fields.itemAt(index).edit();
    }

    function nextField(index) {
        if (index + 1 < fields.count)
            fields.itemAt(index + 1).edit();
        else
            save();
    }

    function save() {
        if (!ready)
            return Notices.show(qsTr("A contact needs a name and a number"));
        const values = kind => lines.filter(l => l.kind === kind && l.value.trim() !== "").map(l => ({
                        type: l.type,
                        value: l.value.trim()
                    }));
        const one = kind => lines.find(l => l.kind === kind).value.trim();
        const data = {
            name: one("name"),
            phones: values("phone"),
            emails: values("email"),
            note: one("note")
        };
        if (contact)
            Contacts.updateContact(contact.id, data);
        else
            Contacts.createContact(data);
        pageStack.pop();
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.contact ? qsTr("Edit contact") : qsTr("New contact")
    }
    SilicaFlickable {
        id: view

        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        contentHeight: column.height + 12 * page.u

        Column {
            id: column

            width: parent.width

            Repeater {
                id: fields

                model: page.lines.length

                Item {
                    id: line

                    required property int index
                    // The line's object stays the same while it is typed in.
                    readonly property var entry: page.lines[index]
                    readonly property string kind: entry.kind

                    function edit() {
                        input.forceActiveFocus();
                    }

                    width: column.width
                    height: 50 * page.u

                    Rectangle {
                        anchors.fill: parent
                        color: input.activeFocus ? Look.raised : Look.black
                    }
                    Rectangle {
                        width: 3 * page.u
                        height: parent.height
                        color: Look.accent
                        visible: input.activeFocus
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: Look.line
                    }
                    TextInput {
                        id: input

                        objectName: line.kind + "Field"
                        anchors {
                            left: parent.left
                            leftMargin: 16 * page.u
                            right: type.visible ? type.left : parent.right
                            rightMargin: 12 * page.u
                            verticalCenter: parent.verticalCenter
                        }
                        text: line.entry.value
                        clip: true
                        color: Look.ink
                        selectionColor: Look.accent
                        inputMethodHints: line.kind === "phone" ? Qt.ImhDialableCharactersOnly : line.kind === "email" ? Qt.ImhEmailCharactersOnly | Qt.ImhNoAutoUppercase : Qt.ImhNone
                        font.family: Theme.fontFamily
                        font.pixelSize: 18 * page.u
                        Accessible.role: Accessible.EditableText
                        Accessible.name: prompt.text
                        onTextEdited: {
                            line.entry.value = text;
                            page._edits++;
                            page._grow(line.index);
                        }
                        onActiveFocusChanged: if (activeFocus)
                            view.contentY = Math.max(0, Math.min(line.y - line.height, view.contentHeight - view.height))
                        Keys.onPressed: event => {
                            switch (event.key) {
                            case Qt.Key_Down:
                            case Qt.Key_Return:
                            case Qt.Key_Enter:
                                page.nextField(line.index);
                                event.accepted = true;
                                return;
                            case Qt.Key_Up:
                                if (line.index > 0)
                                    fields.itemAt(line.index - 1).edit();
                                event.accepted = true;
                                return;
                            }
                            if (line.kind !== "phone" || event.modifiers & Qt.ControlModifier)
                                return;
                            // Digits without Alt, as on the dial pad.
                            const sign = Printed.dialKey(event.text);
                            if (sign !== "" && !event.isAutoRepeat) {
                                insert(cursorPosition, sign);
                                textEdited();
                            }
                            event.accepted = sign !== "" || /^[a-z]$/i.test(event.text);
                        }

                        Text {
                            id: prompt

                            anchors.verticalCenter: parent.verticalCenter
                            visible: input.text === ""
                            text: line.kind === "name" ? qsTr("Name") : line.kind === "phone" ? qsTr("Phone number") : line.kind === "email" ? qsTr("Email") : qsTr("Note")
                            color: Look.muted
                            font: input.font
                        }
                    }
                    // Mobile, home, work: a press goes to the next.
                    MouseArea {
                        id: type

                        property string shown: line.entry.type

                        objectName: line.kind + "Kind"
                        anchors.right: parent.right
                        width: 84 * page.u
                        height: parent.height
                        visible: line.entry.type !== "" && input.text !== ""
                        activeFocusOnTab: visible
                        onClicked: {
                            const kinds = page._kinds[line.kind];
                            shown = kinds[(kinds.indexOf(shown) + 1) % kinds.length];
                            line.entry.type = shown;
                        }
                        Keys.onReturnPressed: clicked(null)
                        Keys.onSpacePressed: clicked(null)
                        Accessible.role: Accessible.Button
                        Accessible.name: kindText.text
                        Accessible.onPressAction: clicked(null)

                        Text {
                            id: kindText

                            anchors.right: parent.right
                            anchors.rightMargin: 16 * page.u
                            anchors.verticalCenter: parent.verticalCenter
                            text: Phone.kindName(type.shown)
                            color: type.activeFocus ? Look.ink : Look.accent
                            font.family: Theme.fontFamily
                            font.pixelSize: 15 * page.u
                            font.underline: type.activeFocus
                        }
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "cancel",
                icon: "back",
                name: qsTr("Cancel")
            },
            {
                id: "save",
                icon: "add-person",
                name: qsTr("Save"),
                off: !page.ready
            }
        ]
        onPicked: id => id === "save" ? page.save() : pageStack.pop()
    }
}
