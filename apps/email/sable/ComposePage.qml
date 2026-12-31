pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Sailfish.Pickers 1.0
import "../MailLogic.js" as Logic
import "Mail.js" as Mail
import "ui"
import "ui/Look.js" as Look

// Writing a message. Down and Enter go from field to field into the text,
// Ctrl+Enter sends, Ctrl+T attaches, and Back keeps a draft.
SablePage {
    id: page

    property var mail
    property var draftStore
    property string draftKey
    property string defaultTo
    property string defaultCc
    property string defaultSubject
    property string defaultBody
    // Files to send, by path.
    property var attachments: []

    readonly property bool serviceReady: mail.accounts !== null && mail.currentAccountId !== ""
    readonly property var fields: ({
            to: toField.text,
            cc: ccField.text,
            bcc: bccField.text,
            subject: subjectField.text,
            body: body.text
        })
    readonly property var to: Logic.parseRecipients(toField.text)
    readonly property var cc: Logic.parseRecipients(ccField.text)
    readonly property var bcc: Logic.parseRecipients(bccField.text)
    readonly property string invalid: to.invalid || cc.invalid || bcc.invalid
    readonly property string kind: Logic.draftKind(draftKey)
    property bool ready: false
    property bool edited: false
    property bool copies: defaultCc !== ""

    objectName: "composePage"
    onFieldsChanged: {
        if (!ready)
            return;
        edited = true;
        autosave.restart();
    }
    onStatusChanged: {
        if (status === PageStatus.Active && !toField.activeFocus && !body.activeFocus)
            (toField.text === "" ? toField : body).forceActiveFocus();
    }
    Component.onCompleted: {
        const d = Logic.parseDrafts(draftStore.value)[draftKey];
        toField.text = d ? d.to || "" : defaultTo;
        ccField.text = d ? d.cc || "" : defaultCc;
        bccField.text = d ? d.bcc || "" : "";
        subjectField.text = d ? d.subject || "" : defaultSubject;
        body.text = d ? d.body || "" : defaultBody;
        copies = ccField.text !== "" || bccField.text !== "";
        body.cursorPosition = 0;
        ready = true;
    }
    // Left any way but by sending or discarding, it is a draft.
    Component.onDestruction: {
        if (edited)
            persistDraft();
    }

    function persistDraft() {
        draftStore.value = Logic.withDraft(draftStore.value, draftKey, fields, Date.now());
    }

    function forget() {
        autosave.stop();
        edited = false;
        draftStore.value = Logic.withDraft(draftStore.value, draftKey, {
            to: "",
            cc: "",
            bcc: "",
            subject: "",
            body: ""
        }, 0);
    }

    function send() {
        if (!serviceReady)
            return Notices.show(qsTr("Add a mail account before sending"));
        if (invalid !== "")
            return Notices.show(qsTr("“%1” isn't an email address").arg(invalid));
        if (to.recipients.length === 0) {
            toField.forceActiveFocus();
            return Notices.show(qsTr("Add a recipient first"));
        }
        if (mail.send(to.recipients.join(", "), cc.recipients.join(", "), bcc.recipients.join(", "), subjectField.text, body.text, attachments)) {
            forget();
            Notices.show(qsTr("Sending message"));
        } else {
            persistDraft();
            Notices.show(qsTr("Your message wasn't sent. It's saved as a draft."));
        }
        pageStack.pop();
    }

    function showCopies() {
        copies = true;
        ccField.forceActiveFocus();
    }

    function attach() {
        pageStack.push(picker);
    }

    function discard() {
        forget();
        pageStack.pop();
    }

    function showMenu() {
        menu.show("", [
            {
                icon: "send",
                name: qsTr("Send"),
                key: "Alt/Ctrl ↵",
                act: () => page.send()
            },
            {
                icon: "attach",
                name: qsTr("Attach a file"),
                key: "Ctrl T",
                act: () => page.attach()
            },
            copies ? null : {
                icon: "people",
                name: qsTr("Add Cc and Bcc"),
                act: () => page.showCopies()
            }].concat(attachments.map(path => ({
                    icon: "close",
                    name: qsTr("Remove %1").arg(page.fileName(path)),
                    act: () => page.attachments = page.attachments.filter(p => p !== path)
                })), [
            {
                icon: "edit",
                name: qsTr("Keep as a draft"),
                act: () => {
                    page.persistDraft();
                    pageStack.pop();
                }
            },
            {
                icon: "delete",
                name: qsTr("Discard"),
                act: () => page.discard()
            }
        ]));
    }

    function fileName(path) {
        return path.substring(path.lastIndexOf("/") + 1);
    }

    keyed: event => {
        if (event.key === Qt.Key_Menu) {
            showMenu();
            return true;
        }
        return chord(event);
    }

    // The text takes Ctrl with a letter as its own, so it asks here first.
    function chord(event) {
        const control = (event.modifiers & Qt.ControlModifier) !== 0;
        const alt = (event.modifiers & (Qt.AltModifier | Qt.GroupSwitchModifier)) !== 0;
        if ((!control && !alt) || (event.modifiers & (Qt.ShiftModifier | Qt.MetaModifier)))
            return false;
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (!event.isAutoRepeat)
                send();
        } else if (control && !alt && event.key === Qt.Key_T) {
            if (!event.isAutoRepeat)
                attach();
        } else {
            return false;
        }
        return true;
    }

    Timer {
        id: autosave

        interval: 2000
        onTriggered: page.persistDraft()
    }
    Component {
        id: picker

        FilePickerPage {
            title: qsTr("Attach a file")
            onSelectedContentPropertiesChanged: {
                const path = selectedContentProperties.filePath;
                if (page.attachments.indexOf(path) < 0)
                    page.attachments = page.attachments.concat([path]);
            }
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.kind === "forward" ? qsTr("Forward") : page.kind === "replyAll" ? qsTr("Reply all") : page.kind === "reply" ? qsTr("Reply") : qsTr("New message")
        note: page.mail.currentAccountName
    }
    SilicaFlickable {
        id: sheet

        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        contentHeight: form.height
        clip: true

        // Keeps the line being written in sight.
        function follow(y, h) {
            const top = body.mapToItem(form, 0, y).y;
            if (top < contentY)
                contentY = Math.max(0, top - 8 * page.u);
            else if (top + h > contentY + height)
                contentY = top + h - height + 8 * page.u;
        }

        Column {
            id: form

            width: parent.width

            AddressField {
                id: toField

                objectName: "toField"
                width: parent.width
                u: page.u
                label: qsTr("To")
                wrong: page.to.invalid
                KeyNavigation.down: page.copies ? ccField : subjectField
            }
            AddressField {
                id: ccField

                objectName: "ccField"
                width: parent.width
                visible: page.copies
                u: page.u
                label: qsTr("Cc")
                wrong: page.cc.invalid
                KeyNavigation.up: toField
                KeyNavigation.down: bccField
            }
            AddressField {
                id: bccField

                objectName: "bccField"
                width: parent.width
                visible: page.copies
                u: page.u
                label: qsTr("Bcc")
                wrong: page.bcc.invalid
                KeyNavigation.up: ccField
                KeyNavigation.down: subjectField
            }
            AddressField {
                id: subjectField

                objectName: "subjectField"
                width: parent.width
                u: page.u
                label: qsTr("Subject")
                KeyNavigation.up: page.copies ? bccField : toField
                KeyNavigation.down: body
            }
            Repeater {
                model: page.attachments

                ListRow {
                    required property string modelData

                    objectName: "attached"
                    width: form.width
                    contentHeight: 40 * page.u
                    u: page.u
                    lead: 46
                    title: page.fileName(modelData)
                    trailing: qsTr("Remove")
                    activeFocusOnTab: false
                    onClicked: page.attachments = page.attachments.filter(p => p !== modelData)

                    SableIcon {
                        x: 16 * page.u
                        y: (40 * page.u - height) / 2
                        name: "attach"
                        size: 20 * page.u
                    }
                }
            }
            TextEdit {
                id: body

                objectName: "body"
                x: 16 * page.u
                width: form.width - 2 * x
                height: Math.max(implicitHeight, sheet.height - y)
                topPadding: 10 * page.u
                bottomPadding: 12 * page.u
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                color: Look.ink
                selectionColor: Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 17 * page.u
                onCursorRectangleChanged: if (activeFocus)
                    sheet.follow(cursorRectangle.y, cursorRectangle.height)
                onActiveFocusChanged: if (!activeFocus)
                    sheet.contentY = 0
                Keys.onPressed: event => {
                    if (page.chord(event))
                        event.accepted = true;
                    else if (event.key === Qt.Key_Up && cursorRectangle.y <= topPadding + 1) {
                        event.accepted = true;
                        subjectField.forceActiveFocus();
                    }
                }

                Text {
                    y: body.topPadding
                    visible: body.text === "" && !body.preeditText
                    text: qsTr("Message")
                    color: Look.outline
                    font: body.font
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
                id: "attach",
                icon: "attach",
                name: qsTr("Attach"),
                count: page.attachments.length
            },
            {
                id: "copies",
                icon: "people",
                name: qsTr("Cc and Bcc"),
                on: page.copies
            },
            {
                id: "send",
                icon: "send",
                name: qsTr("Send"),
                main: true
            },
            {
                id: "discard",
                icon: "delete",
                name: qsTr("Discard")
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "send")
                page.send();
            else if (id === "attach")
                page.attach();
            else if (id === "copies")
                page.showCopies();
            else if (id === "discard")
                page.discard();
            else
                page.showMenu();
        }
    }
}
