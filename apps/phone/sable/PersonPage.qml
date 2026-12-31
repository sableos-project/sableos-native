pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "People.js" as People
import "ui"
import "ui/Look.js" as Look

// One person: every number to call or text, the addresses and the note.
SablePage {
    id: page

    property var desk
    property int contactId: -1
    readonly property var contact: desk.contacts.find(c => c.id === contactId) || null
    readonly property var numbers: contact ? People.numbers(contact) : []
    readonly property bool blocked: numbers.length > 0 && numbers.every(n => desk.rules.isBlocked(n.value))
    readonly property var rows: numbers.map(n => ({
                kind: "number",
                type: n.type,
                value: n.value
            })).concat(contact ? People.emails(contact).map(e => ({
                kind: "email",
                type: e.type,
                value: e.value
            })) : [], contact && contact.note ? [
        {
            kind: "note",
            type: "",
            value: contact.note
        }
    ] : [], numbers.length > 0 ? [
        {
            kind: "ring",
            type: "",
            value: qsTr("Ringtone")
        }
    ] : [])

    objectName: "personPage"
    onStatusChanged: if (status === PageStatus.Active)
        desk.rings.refresh()

    function open(row) {
        if (row.kind === "number")
            desk.host.call(row.value);
        else if (row.kind === "ring")
            desk.ringOf(contact);
        else
            rowMenu(row);
    }

    function rowMenu(row) {
        if (row.kind === "ring")
            open(row);
        else if (row.kind === "number")
            menu.show(Phone.format(row.value), desk.callLines(row.value).concat(desk.numberActions(row.value, contact.name)));
        else
            menu.show(row.value, [
                {
                    icon: "copy",
                    name: qsTr("Copy"),
                    act: () => {
                        Clipboard.text = row.value;
                        Notices.show(qsTr("Copied"));
                    }
                }
            ]);
    }

    function act(id) {
        if (!contact)
            return;
        switch (id) {
        case "edit":
            return desk.edit(contact);
        case "star":
            return desk.star(contact);
        case "block":
            const blocking = !blocked;
            numbers.filter(n => desk.rules.isBlocked(n.value) !== blocking).forEach(n => blocking ? desk.rules.block(n.value) : desk.rules.unblock(n.value));
            return Notices.show(blocking ? qsTr("%1 is blocked").arg(contact.name) : qsTr("%1 can call again").arg(contact.name));
        case "delete":
            return deleting.execute(qsTr("Deleted %1").arg(contact.name), () => {
                Contacts.deleteContact(page.contactId);
                pageStack.pop();
            });
        }
    }

    RemorsePopup {
        id: deleting
    }

    keyed: event => {
        if (event.isAutoRepeat || event.modifiers & Qt.ControlModifier)
            return false;
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (row || list.count === 0)
                return false;
            list.currentIndex = 0;
            list.currentItem.forceActiveFocus();
            return true;
        case Qt.Key_T:
            if (numbers.length > 0)
                desk.host.sendMessage(row && row.kind === "number" ? row.value : numbers[0].value);
            return true;
        case Qt.Key_E:
            act("edit");
            return true;
        case Qt.Key_F:
            act("star");
            return true;
        case Qt.Key_B:
            act("block");
            return true;
        case Qt.Key_R:
            if (numbers.length > 0)
                desk.ringOf(contact);
            return true;
        case Qt.Key_D:
            act("delete");
            return true;
        case Qt.Key_Menu:
            if (row)
                rowMenu(row);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.contact ? page.contact.name : ""
        note: page.blocked ? qsTr("Blocked") : ""
    }
    SilicaListView {
        id: list

        objectName: "details"
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        model: page.rows
        currentIndex: -1
        delegate: ListRow {
            id: row

            required property var modelData
            readonly property bool number: modelData.kind === "number"

            objectName: "detailRow"
            width: list.width
            u: page.u
            lead: 56
            tail: number ? 60 : 16
            title: number ? Phone.format(modelData.value) : modelData.value
            detail: modelData.kind === "ring" ? page.desk.rings.summary("person", page.numbers.map(n => n.value)) || qsTr("As other calls") : modelData.kind === "note" ? qsTr("Note") : Phone.kindName(modelData.type)
            onClicked: page.open(modelData)
            onMenuRequested: page.rowMenu(modelData)

            SableIcon {
                x: 18 * row.u
                y: (row.contentHeight - height) / 2
                name: row.number ? "call" : row.modelData.kind === "email" ? "mail" : row.modelData.kind === "ring" ? "bell" : "edit"
                size: 24 * row.u
                color: row.number ? Look.callText : Look.ink
            }
            MouseArea {
                objectName: "text"
                anchors.right: parent.right
                anchors.rightMargin: 10 * row.u
                width: 44 * row.u
                height: row.contentHeight
                visible: row.number
                onClicked: page.desk.host.sendMessage(row.modelData.value)
                Accessible.role: Accessible.Button
                Accessible.name: qsTr("Send message")
                Accessible.onPressAction: clicked(null)

                SableIcon {
                    anchors.centerIn: parent
                    name: "message"
                    size: 24 * row.u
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
                id: "edit",
                icon: "edit",
                name: qsTr("Edit")
            },
            {
                id: "star",
                icon: "favourite",
                name: qsTr("Favourite"),
                on: !!(page.contact && page.contact.favorite)
            },
            {
                id: "block",
                icon: "block",
                name: page.blocked ? qsTr("Unblock") : qsTr("Block"),
                off: page.numbers.length === 0
            },
            {
                id: "delete",
                icon: "delete",
                name: qsTr("Delete")
            }
        ]
        onPicked: id => page.act(id)
    }
}
