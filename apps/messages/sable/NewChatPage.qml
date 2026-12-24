pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../MessagesLogic.js" as Logic
import "Chats.js" as Chats
import "ui"

// Who a new message is for: a name or a number. Enter takes the number typed
// or the first person listed.
SablePage {
    id: page

    property var desk
    readonly property var app: desk.host
    // Shared text and pictures, for the new conversation.
    property string sharedText
    property var sharedAttachments: []
    readonly property string typed: to.text.trim()
    readonly property bool started: typed !== "" || sharedText !== "" || sharedAttachments.length > 0
    readonly property bool isNumber: Logic.isPhoneNumber(typed)
    readonly property var matches: Chats.people(desk.contacts, typed)
    readonly property var rows: isNumber ? [
        {
            number: Logic.normaliseNumber(typed),
            name: Sms.formatNumber(Logic.normaliseNumber(typed)),
            kind: qsTr("Send to this number")
        }
    ].concat(matches) : matches

    objectName: "newChatPage"
    onStatusChanged: if (status === PageStatus.Active)
        to.forceActiveFocus()

    function start(row) {
        app.startConversation(row.number, row.contact ? row.name : "", sharedText, sharedAttachments);
    }

    keyed: event => {
        if (!to.activeFocus && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            to.forceActiveFocus();
            to.text += event.text;
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("New message")
    }
    Field {
        id: to

        objectName: "to"
        anchors.top: title.bottom
        width: parent.width
        height: implicitHeight
        u: page.u
        label: qsTr("To")
        hint: qsTr("Name or number")
        input.inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
        onEntered: if (page.rows.length > 0 && page.typed !== "")
            page.start(page.rows[0])
        Keys.onDownPressed: if (list.count > 0) {
            list.currentIndex = 0;
            list.forceActiveFocus();
            list.currentItem.forceActiveFocus();
        }
    }
    Item {
        anchors {
            top: to.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "people"
            anchors.fill: parent
            model: page.rows
            currentIndex: -1
            delegate: ChatRow {
                required property var modelData

                objectName: "personRow"
                width: list.width
                u: page.u
                name: modelData.name
                detail: modelData.contact ? modelData.kind + "  " + Sms.formatNumber(modelData.number) : modelData.kind
                onClicked: page.start(modelData)
            }

            VerticalScrollDecorator {}
        }
        EmptyNote {
            u: page.u
            visible: list.count === 0
            title: page.typed === "" ? qsTr("No contacts yet") : qsTr("Nobody found")
            text: qsTr("Type a phone number to write to it.")
        }
    }
}
