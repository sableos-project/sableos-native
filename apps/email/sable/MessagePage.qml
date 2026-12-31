pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Mail.js" as Mail
import "ui"
import "ui/Look.js" as Look

// One message. R, L and F answer it, D deletes, E archives, U leaves it
// unread, N and P are the next and the previous one, I shows its pictures.
SablePage {
    id: page

    property var app
    property string messageId
    readonly property var msg: messageId !== "" ? app.mail.openMessage(messageId) : ({})
    readonly property var from: Mail.person(msg.from)
    readonly property string dateText: msg.date ? Qt.formatDateTime(msg.date, Qt.locale().dateTimeFormat(Locale.ShortFormat)) : ""
    readonly property string html: msg.bodyHtml || ""
    readonly property var attachments: msg.attachments || []
    property var savedPaths: ({})
    // Where the attachment being fetched is in the message, and whether to
    // open it after.
    property string fetching
    property bool openWhenSaved: false
    // Pictures from the web load for this message only, once asked.
    property bool showImages: false
    property bool everyone: false

    objectName: "messagePage"
    onStatusChanged: if (status === PageStatus.Active)
        page.forceActiveFocus()
    onMessageIdChanged: {
        savedPaths = {};
        fetching = "";
        showImages = false;
        everyone = false;
        text.contentY = 0;
    }

    function openAttachment(location) {
        if (savedPaths[location])
            Qt.openUrlExternally("file://" + savedPaths[location]);
        else
            saveAttachment(location, true);
    }

    function saveAttachment(location, open) {
        if (fetching !== "" || !location)
            return;
        fetching = location;
        openWhenSaved = open;
        if (!app.mail.saveAttachment(messageId, location)) {
            fetching = "";
            Notices.show(qsTr("Couldn't save the attachment."));
        }
    }

    function move(kind) {
        app.requestMove(messageId, kind);
    }

    function leaveUnread() {
        app.mail.markAsRead(messageId, false);
        app.showInbox();
    }

    function step(by) {
        const next = app.neighbour(messageId, by);
        if (next === "")
            return Notices.show(by > 0 ? qsTr("That was the last message") : qsTr("That was the first message"));
        app.mail.markAsRead(next, true);
        messageId = next;
    }

    // The text moves by a part of the page, or the web page inside it does.
    function scroll(by) {
        text.contentY = Math.max(0, Math.min(text.contentHeight - text.height, text.contentY + by));
    }

    function attachmentMenu(attachment) {
        menu.show(attachment.name || qsTr("Attachment"), [
            {
                icon: "open-book",
                name: qsTr("Open"),
                act: () => page.openAttachment(attachment.location)
            },
            {
                icon: "download",
                name: qsTr("Save to Downloads"),
                act: () => page.saveAttachment(attachment.location, false)
            }
        ]);
    }

    function mainMenu() {
        menu.show(msg.subject || "", [html !== "" && !showImages ? {
                icon: "picture",
                name: qsTr("Show pictures"),
                key: "I",
                act: () => page.showImages = true
            } : null].concat(attachments.map(a => ({
                    icon: "attach",
                    name: a.name || qsTr("Attachment"),
                    act: () => page.openAttachment(a.location)
                })), [
            {
                icon: "unread",
                name: qsTr("Mark as unread"),
                key: "Z",
                act: () => page.leaveUnread()
            },
            {
                icon: "archive",
                name: qsTr("Archive"),
                key: "V",
                act: () => page.move("archive")
            },
            {
                icon: "delete",
                name: qsTr("Delete"),
                key: "D",
                act: () => page.move("trash")
            },
            {
                icon: "next",
                name: qsTr("Next message"),
                key: "N",
                act: () => page.step(1)
            },
            {
                icon: "back",
                name: qsTr("Previous message"),
                key: "P",
                act: () => page.step(-1)
            },
            {
                icon: "copy",
                name: qsTr("Copy the sender's address"),
                act: () => {
                    Clipboard.text = page.from.address;
                    Notices.show(qsTr("Copied"));
                }
            }
        ]));
    }

    keyed: event => {
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.GroupSwitchModifier))
            return false;
        switch (event.key) {
        case Qt.Key_Down:
            scroll(90 * u);
            return true;
        case Qt.Key_Up:
            scroll(-90 * u);
            return true;
        case Qt.Key_Space:
            scroll((event.modifiers & Qt.ShiftModifier ? -0.85 : 0.85) * text.height);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_Menu:
            mainMenu();
            return true;
        case Qt.Key_T:
            text.contentY = 0;
            return true;
        case Qt.Key_B:
            scroll(text.contentHeight);
            return true;
        case Qt.Key_R:
            app.answer(messageId, "reply");
            return true;
        case Qt.Key_L:
            app.answer(messageId, "replyAll");
            return true;
        case Qt.Key_F:
            app.answer(messageId, "forward");
            return true;
        case Qt.Key_I:
            showImages = html !== "";
            return true;
        case Qt.Key_J:
        case Qt.Key_N:
            step(1);
            return true;
        case Qt.Key_K:
        case Qt.Key_P:
            step(-1);
            return true;
        case Qt.Key_U:
        case Qt.Key_Z:
            leaveUnread();
            return true;
        case Qt.Key_V:
            move("archive");
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            move("trash");
            return true;
        case Qt.Key_A:
        case Qt.Key_O:
            if (attachments.length === 0)
                return false;
            openAttachment(attachments[0].location);
            return true;
        }
        return false;
    }

    Connections {
        target: page.app.mail
        ignoreUnknownSignals: true

        function onAttachmentSaved(messageId, location, path) {
            if (messageId !== page.messageId || location !== page.fetching)
                return;
            page.fetching = "";
            page.savedPaths = Object.assign({}, page.savedPaths, {
                [location]: path
            });
            if (page.openWhenSaved)
                Qt.openUrlExternally("file://" + path);
            else
                Notices.show(qsTr("Saved to Downloads"));
        }
        function onAttachmentFailed(messageId, location) {
            if (messageId !== page.messageId || location !== page.fetching)
                return;
            page.fetching = "";
            Notices.show(qsTr("Couldn't download the attachment. Check the connection and try again."));
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.msg.subject || qsTr("(No subject)")
    }
    // Who from and to whom; a tap or Enter names everyone.
    MouseArea {
        id: head

        objectName: "head"
        anchors.top: title.bottom
        width: parent.width
        height: Math.max(56 * page.u, lines.height + 14 * page.u)
        onClicked: page.everyone = !page.everyone

        Rectangle {
            id: tile

            x: 16 * page.u
            y: 8 * page.u
            width: 40 * page.u
            height: width
            radius: 4 * page.u
            color: Look.line

            Text {
                anchors.centerIn: parent
                text: Mail.initials(page.from.name)
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 16 * page.u
            }
        }
        Column {
            id: lines

            anchors {
                left: tile.right
                leftMargin: 14 * page.u
                right: parent.right
                rightMargin: 16 * page.u
            }
            y: 7 * page.u

            Text {
                objectName: "sender"
                width: parent.width - when.width - 8 * page.u
                text: page.everyone && page.from.name !== page.from.address ? page.from.name + "  " + page.from.address : page.from.name
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * page.u
                font.weight: Font.DemiBold
            }
            Text {
                objectName: "addressees"
                width: parent.width
                text: page.everyone ? qsTr("to %1").arg((page.msg.to || []).concat(page.msg.cc || []).join(", ")) : Mail.addressees(page.msg, page.app.ownAddress)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                wrapMode: page.everyone ? Text.Wrap : Text.NoWrap
                maximumLineCount: page.everyone ? 5 : 1
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * page.u
            }
        }
        Text {
            id: when

            anchors.right: parent.right
            anchors.rightMargin: 16 * page.u
            y: 10 * page.u
            text: page.dateText
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * page.u
        }
    }
    Column {
        id: files

        objectName: "attachments"
        anchors.top: head.bottom
        width: parent.width

        // More than two would push the message off the screen; the menu has all.
        Repeater {
            model: page.attachments.slice(0, 2)

            MouseArea {
                id: file

                required property var modelData
                required property int index

                objectName: "attachment"
                width: files.width
                height: 40 * page.u
                onClicked: page.openAttachment(modelData.location)
                onPressAndHold: page.attachmentMenu(modelData)
                Accessible.role: Accessible.Button
                Accessible.name: modelData.name || qsTr("Attachment")
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    x: 16 * page.u
                    y: 2 * page.u
                    width: parent.width - 2 * x
                    height: 36 * page.u
                    color: file.pressed ? Look.raised : Look.black
                    border.width: 1
                    border.color: Look.outline

                    SableIcon {
                        x: 12 * page.u
                        anchors.verticalCenter: parent.verticalCenter
                        name: /pdf$/i.test(file.modelData.mime || "") ? "pdf" : /^image/.test(file.modelData.mime || "") ? "picture" : "attach"
                        size: 21 * page.u
                    }
                    Text {
                        x: 42 * page.u
                        width: parent.width - x - weight.width - 20 * page.u
                        anchors.verticalCenter: parent.verticalCenter
                        text: file.modelData.name || qsTr("Attachment")
                        textFormat: Text.PlainText
                        elide: Text.ElideMiddle
                        color: Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 15 * page.u
                    }
                    Text {
                        id: weight

                        anchors.right: parent.right
                        anchors.rightMargin: 12 * page.u
                        anchors.verticalCenter: parent.verticalCenter
                        text: page.fetching === file.modelData.location ? qsTr("Fetching…") : file.index === 1 && page.attachments.length > 2 ? qsTr("and %1 more").arg(page.attachments.length - 2) : Mail.size(file.modelData.size || 0)
                        color: Look.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: 13 * page.u
                    }
                }
            }
        }
    }
    Item {
        id: body

        anchors {
            top: files.bottom
            topMargin: 4 * page.u
            bottom: bar.top
        }
        width: parent.width
        clip: true

        Rectangle {
            width: parent.width
            height: 1
            color: Look.line
        }
        SilicaFlickable {
            id: text

            objectName: "bodyFlick"
            anchors.fill: parent
            visible: page.html === ""
            contentHeight: plain.height

            Text {
                id: plain

                objectName: "plainBody"
                x: 16 * page.u
                width: body.width - 2 * x
                topPadding: 10 * page.u
                bottomPadding: 24 * page.u
                text: page.msg.bodyPlain || qsTr("This message has no text.")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * page.u
            }

            VerticalScrollDecorator {}
        }
        // The page inside takes the scrolling keys; the letters stay ours.
        FocusScope {
            anchors.fill: parent
            focus: page.html !== ""
            visible: page.html !== ""
            Keys.priority: Keys.BeforeItem
            Keys.onPressed: event => event.accepted = event.key !== Qt.Key_Up && event.key !== Qt.Key_Down && event.key !== Qt.Key_Space && !page.menu.open && page.keyed(event)

            Loader {
                objectName: "htmlBody"
                anchors.fill: parent
                focus: true
                active: page.html !== ""
                source: "../pages/MailHtmlBody.qml"
                onLoaded: {
                    item.focus = true;
                    item.html = Qt.binding(() => page.html);
                    item.remoteImages = Qt.binding(() => page.showImages);
                }
            }
        }
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "delete",
                icon: "delete",
                name: qsTr("Delete")
            },
            {
                id: "replyAll",
                icon: "reply-all",
                name: qsTr("Reply all")
            },
            {
                id: "reply",
                icon: "reply",
                name: qsTr("Reply"),
                main: true
            },
            {
                id: "forward",
                icon: "forward",
                name: qsTr("Forward")
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "menu")
                page.mainMenu();
            else if (id === "delete")
                page.move("trash");
            else
                page.app.answer(page.messageId, id);
        }
    }
}
