pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Sailfish.Pickers 1.0
import "../MessagesLogic.js" as Logic
import "Chats.js" as Chats
import "People.js" as People
import "ui"
import "ui/Look.js" as Look
import "ui/Sims.js" as Sims

// A conversation. Typing writes, Enter sends, Up goes into the messages and
// Enter or the menu key there says what can be done with one.
SablePage {
    id: page

    property var desk
    readonly property var app: desk.host
    property var conversation
    property var messages: []
    readonly property string number: conversation.contactNumber
    readonly property string name: Chats.name(conversation, desk.names)
    readonly property bool canCall: People.numberKey(number) !== ""
    readonly property bool blocked: desk.rules.isBlocked(number)
    property string pendingText: ""
    readonly property bool canLater: pendingText === "" && input.text.trim() !== "" && attachments.length === 0
    // A day chosen to send on, until its time is.
    property var dayPicked: null
    property string problem: ""
    // Pictures to send with the text, as MMS: [{contentType, filePath, name}].
    property var attachments: []
    readonly property bool canSend: Telephony.hasModem && pendingText === "" && (input.text.trim() !== "" || attachments.length > 0)
    // With two SIMs, the one this chat goes by until the button beside the
    // text picks the other; 0 to be asked. Pictures go by it as texts do,
    // whichever SIM has mobile data.
    readonly property bool twoSims: Telephony.sims.length > 1
    readonly property int textsSim: Telephony.textsSim
    property int otherSim: 0
    property int chatSim: 0
    readonly property int sim: !twoSims ? 0 : otherSim || (Telephony.sims.some(s => s.slot === chatSim) ? chatSim : 0)

    // Texts are read while the conversation is on screen, not while it waits
    // behind another app.
    readonly property bool reading: status === PageStatus.Active && Application.state === Qt.ApplicationActive

    objectName: "chatPage"
    onReadingChanged: markRead()
    onStatusChanged: {
        if (status !== PageStatus.Active)
            return;
        input.forceActiveFocus();
        if (dayPicked)
            Qt.callLater(pickHour);
    }
    Component.onCompleted: {
        load();
        input.text = app.drafts[conversation.id] || "";
        input.cursorPosition = input.length;
    }

    function markRead() {
        const current = app.conversations.find(c => c.id === conversation.id);
        if (reading && current && current.unreadCount > 0)
            Sms.markAsRead(conversation.id);
    }

    function load() {
        messages = Logic.messageRows(Sms.getMessages(conversation.id));
        findSim();
        list.currentIndex = -1;
        list.positionViewAtEnd();
    }

    function send() {
        if (!canSend)
            return;
        problem = "";
        if (twoSims && sim === 0) {
            menu.show(qsTr("Send with"), Sims.lines(Telephony.sims, "message", slot => {
                otherSim = slot;
                send();
            }));
            return;
        }
        if (withoutService(() => send()))
            return;
        if (attachments.length > 0) {
            sendMms(input.text.trim(), attachments, sim);
            attachments = [];
            input.text = "";
            return load();
        }
        pendingText = input.text.trim();
        waiting.restart();
        sendText(pendingText, sim);
    }

    // Whether this chat's SIM can't send now: then the other one is offered, or
    // it says why.
    function withoutService(act) {
        if (Sims.reaches(Telephony.sims, sim))
            return false;
        const offered = Sims.offerOther(Telephony.sims, sim, menu, "message", slot => {
            otherSim = slot;
            act();
        });
        if (!offered)
            problem = qsTr("No service. Your message is kept here.");
        return true;
    }

    function findSim() {
        chatSim = twoSims ? Sms.simFor(number) : 0;
    }
    onTwoSimsChanged: findSim()
    // Another for new chats; this one may have none of its own yet.
    onTextsSimChanged: findSim()

    function sendText(text, slot) {
        if (slot > 0)
            Sms.sendMessageFrom(number, text, slot);
        else
            Sms.sendMessage(number, text);
    }

    function sendMms(text, parts, slot) {
        if (slot > 0)
            Sms.sendMmsFrom([number], text, parts, slot);
        else
            Sms.sendMms([number], text, parts);
    }

    // Times to send at, from a moment on: [{name, at}], at in milliseconds.
    function laterTimes(from) {
        const hour = (days, h) => new Date(from.getFullYear(), from.getMonth(), from.getDate() + days, h).getTime();
        const now = from.getTime();
        return [
            {
                name: qsTr("In an hour"),
                at: now + 3600000
            },
            hour(0, 18) - now > 3600000 ? {
                name: qsTr("This evening"),
                at: hour(0, 18)
            } : null,
            {
                name: qsTr("Tomorrow morning"),
                at: hour(1, 8)
            },
            {
                name: qsTr("Tomorrow evening"),
                at: hour(1, 18)
            }
        ].filter(t => t);
    }

    function clock(at) {
        return new Date(at).toLocaleTimeString(Qt.locale(), Locale.ShortFormat);
    }

    function askWhen() {
        if (!canLater)
            return;
        menu.show(qsTr("Send later"), laterTimes(new Date()).map(t => ({
                    icon: "clock",
                    name: qsTr("%1, %2").arg(t.name).arg(clock(t.at)),
                    act: () => sendLater(t.at)
                })).concat([
            {
                icon: "calendar",
                name: qsTr("Another time"),
                act: pickDay
            }
        ]));
    }

    function pickDay() {
        const day = pageStack.push("Sailfish.Silica.DatePickerDialog", {
            date: new Date()
        });
        // The time once the day's page has gone.
        day.accepted.connect(() => page.dayPicked = day.date);
    }

    function pickHour() {
        const day = dayPicked;
        const now = new Date();
        dayPicked = null;
        const time = pageStack.push("Sailfish.Silica.TimePickerDialog", {
            hour: (now.getHours() + 1) % 24,
            minute: 0
        });
        time.accepted.connect(() => sendLater(new Date(day.getFullYear(), day.getMonth(), day.getDate(), time.hour, time.minute).getTime()));
    }

    function sendLater(at) {
        problem = "";
        if (at <= Date.now()) {
            problem = qsTr("That time has passed.");
            return;
        }
        if (twoSims && sim === 0) {
            menu.show(qsTr("Send with"), Sims.lines(Telephony.sims, "message", slot => {
                otherSim = slot;
                sendLater(at);
            }));
            return;
        }
        if (Sms.sendLater(number, input.text.trim(), sim, at) <= 0) {
            problem = qsTr("The message couldn't be kept for later.");
            return;
        }
        input.text = "";
        load();
    }

    // A text that waits goes at once, and no longer later.
    function sendNow(message) {
        if (Sms.deleteMessage(message.id))
            sendText(message.text, message.sim || 0);
        load();
    }

    // Back into the field, to change it or its time.
    function change(message) {
        if (!Sms.deleteMessage(message.id))
            return;
        input.text = message.text;
        input.cursorPosition = input.length;
        input.forceActiveFocus();
        load();
    }

    function switchSim() {
        otherSim = Sims.other(Telephony.sims, sim);
    }

    // A message that failed goes again, with its pictures read back from
    // where they were stored, and the failed one goes.
    function retry(message) {
        problem = "";
        if (withoutService((message.attachments || []).length > 0, () => retry(message)))
            return;
        const parts = (message.attachments || []).map(a => ({
                    contentType: a.contentType,
                    filePath: Sms.openAttachment(a.id, a.name),
                    name: a.name
                }));
        if (parts.some(p => p.filePath === "")) {
            problem = qsTr("The picture couldn't be read again.");
            return;
        }
        if (parts.length > 0)
            sendMms(message.text, parts, twoSims ? sim : 0);
        else
            sendText(message.text, twoSims ? sim : 0);
        Sms.deleteMessage(message.id);
        load();
    }

    function attach() {
        if (Sms.mmsAvailable)
            pageStack.push(picker);
        else
            problem = qsTr("Pictures go as MMS, which isn't available on this phone.");
    }

    // telephonyd's SendFailed codes.
    function reasonText(reason) {
        switch (reason) {
        case "no-modem":
            return qsTr("Not sent. The phone's modem isn't ready yet; try again in a moment.");
        case "no-smsc":
            return qsTr("Not sent. This SIM has no message centre number; your carrier can set one.");
        case "network":
            return qsTr("Not sent. No mobile network is available; check the signal and try again.");
        case "not-over-wifi":
            return qsTr("Not sent. Your carrier didn't take the picture over Wi-Fi calling; try again on the mobile network.");
        case "sim":
            return qsTr("Not sent. Check the SIM card.");
        case "refused":
            return qsTr("Not sent. The network refused the message.");
        case "attachment":
            return qsTr("Not sent. An attachment couldn't be read.");
        case "too-large":
            return qsTr("Not sent. It's too large to send as a picture message.");
        case "mms-unavailable":
            return qsTr("Not sent. Picture messages aren't set up for this SIM.");
        }
        return qsTr("Not sent. Try again.");
    }

    function dayOf(message) {
        const at = new Date(message.timestamp);
        const today = new Date();
        if (at.toDateString() === new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1).toDateString())
            return qsTr("Tomorrow");
        const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1);
        if (at.toDateString() === today.toDateString())
            return qsTr("Today");
        if (at.toDateString() === yesterday.toDateString())
            return qsTr("Yesterday");
        return at.toLocaleDateString(Qt.locale(), at.getFullYear() === today.getFullYear() ? "dddd, d MMMM" : "d MMMM yyyy");
    }

    function openPicture(path) {
        pageStack.push(picture, {
            source: "file://" + path
        });
    }

    function messageMenu(message) {
        const shown = (message.attachments || []).filter(a => a.contentType.indexOf("image/") === 0)[0];
        menu.show("", [message.status === "later" ? {
                icon: "send",
                name: qsTr("Send now"),
                act: () => sendNow(message)
            } : null, message.status === "later" ? {
                icon: "edit",
                name: qsTr("Change"),
                act: () => change(message)
            } : null, message.status === "failed" ? {
                icon: "refresh",
                name: qsTr("Try again"),
                act: () => retry(message)
            } : null, shown ? {
                icon: "picture",
                name: qsTr("Open picture"),
                act: () => openPicture(Sms.openAttachment(shown.id, shown.name))
            } : null].concat(Chats.links(message.text).map(l => ({
                    icon: "network",
                    name: l.replace(/^https?:\/\/(www\.)?/i, ""),
                    act: () => Qt.openUrlExternally(l)
                })), message.text ? [
            {
                icon: "copy",
                name: qsTr("Copy"),
                act: () => {
                    Clipboard.text = message.text;
                    Notices.show(qsTr("Copied"));
                }
            },
            {
                icon: "forward",
                name: qsTr("Forward"),
                act: () => app.newMessage(message.text)
            }
        ] : [], [
            {
                icon: "delete",
                name: qsTr("Delete message"),
                act: () => remove(message)
            }
        ]));
    }

    function remove(message) {
        remorse.execute(qsTr("Deleting message"), () => {
            Sms.deleteMessage(message.id);
            page.load();
        });
    }

    function mainMenu() {
        const id = conversation.id;
        const kept = messages.length > 0;
        const pinned = app.pinnedIds.indexOf(id) >= 0;
        const archived = app.archivedIds.indexOf(id) >= 0;
        menu.show(name, desk.numberActions(number, name).concat([
            {
                icon: "attach",
                name: qsTr("Attach a picture"),
                act: () => attach()
            },
            canLater ? {
                icon: "clock",
                name: qsTr("Send later"),
                act: () => Qt.callLater(askWhen)
            } : null, kept ? {
                icon: pinned ? "unpin" : "pin",
                name: pinned ? qsTr("Unpin") : qsTr("Pin to the top"),
                act: () => app.setPinned(id, !pinned)
            } : null, kept ? {
                icon: archived ? "message" : "archive",
                name: archived ? qsTr("Move to chats") : qsTr("Archive"),
                act: () => {
                    app.setArchived(id, !archived);
                    pageStack.pop();
                }
            } : null, kept ? {
                icon: "delete",
                name: qsTr("Delete chat"),
                act: () => remorse.execute(qsTr("Deleting chat"), () => {
                        page.app.deleteConversation(id);
                        pageStack.pop();
                    })
            } : null]));
    }

    keyed: event => {
        const message = list.activeFocus ? messages[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Menu:
            if (message)
                messageMenu(message);
            else
                mainMenu();
            return true;
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            if (!message || event.isAutoRepeat)
                return false;
            remove(message);
            return true;
        case Qt.Key_Down:
            input.forceActiveFocus();
            return true;
        }
        if (!input.activeFocus && !(event.modifiers & Qt.ControlModifier) && /^[^\x00-\x1f\x7f]$/.test(event.text)) {
            input.forceActiveFocus();
            input.insert(input.cursorPosition, event.text);
            return true;
        }
        return false;
    }

    // Into the messages from below.
    function enterList() {
        if (list.count === 0)
            return;
        list.currentIndex = list.count - 1;
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    RemorsePopup {
        id: remorse
    }
    Timer {
        id: waiting

        interval: 30000
        onTriggered: {
            page.pendingText = "";
            page.problem = qsTr("Couldn't confirm the message was sent. Check the chat before sending again.");
        }
    }
    Connections {
        target: Sms

        function onMessageSent(recipient, timestamp) {
            if (page.pendingText !== "" && Logic.sameNumber(recipient, page.number)) {
                waiting.stop();
                if (input.text.trim() === page.pendingText)
                    input.text = "";
                page.pendingText = "";
            }
            page.load();
        }
        function onSendFailed(recipient, reason) {
            if (page.pendingText === "" || (recipient !== "" && !Logic.sameNumber(recipient, page.number)))
                return;
            console.warn("Messages: send failed:", reason);
            waiting.stop();
            page.pendingText = "";
            page.problem = page.reasonText(reason);
            // What failed is in the chat now, to be tried again from there.
            page.load();
            if (page.messages.some(m => m.status === "failed" && m.text === input.text.trim()))
                input.text = "";
        }
        function onMessageStatusChanged(id, status) {
            page.load();
        }
        function onMessageReceived(sender, text, timestamp) {
            if (Logic.sameNumber(sender, page.number))
                page.load();
        }
    }
    Connections {
        target: page.app

        function onConversationsChanged() {
            page.markRead();
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.name
        icon: page.canCall ? "call" : ""
        iconName: qsTr("Call")
        icon2: "menu"
        icon2Name: qsTr("More")
        onIconClicked: page.desk.call(page.number)
        onIcon2Clicked: page.mainMenu()
    }
    Item {
        anchors {
            top: title.bottom
            bottom: composer.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "messages"
            anchors.fill: parent
            model: page.messages
            currentIndex: -1
            onHeightChanged: if (currentIndex < 0)
                positionViewAtEnd()
            delegate: Bubble {
                required property var modelData

                objectName: "bubble"
                width: list.width
                u: page.u
                message: modelData
                day: modelData.showDay ? page.dayOf(modelData) : ""
                onClicked: failed ? page.retry(modelData) : page.messageMenu(modelData)
                onMenuRequested: page.messageMenu(modelData)
                onPictureOpened: path => page.openPicture(path)
            }

            VerticalScrollDecorator {}
        }
        EmptyNote {
            u: page.u
            visible: list.count === 0
            title: qsTr("No messages yet")
            text: Sms.formatNumber(page.number)
        }
    }
    Rectangle {
        id: composer

        anchors.bottom: parent.bottom
        width: parent.width
        height: column.height
        color: Look.raised

        Rectangle {
            width: parent.width
            height: 1
            color: Look.line
        }
        Column {
            id: column

            width: parent.width

            Text {
                objectName: "problem"
                x: 16 * page.u
                width: parent.width - 2 * x
                topPadding: 6 * page.u
                visible: text !== ""
                text: !Telephony.hasModem ? qsTr("No SIM. Messages can't be sent.") : page.problem !== "" ? page.problem : page.pendingText !== "" ? qsTr("Sending…") : page.blocked ? qsTr("This number is blocked.") : ""
                wrapMode: Text.Wrap
                color: !Telephony.hasModem || page.problem !== "" ? Look.alert : Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 13 * page.u
            }
            Row {
                objectName: "attached"
                x: 16 * page.u
                topPadding: 6 * page.u
                spacing: 6 * page.u
                visible: page.attachments.length > 0

                Repeater {
                    model: page.attachments

                    Image {
                        id: attached

                        required property var modelData
                        required property int index

                        width: 56 * page.u
                        height: width
                        fillMode: Image.PreserveAspectCrop
                        sourceSize.width: width
                        asynchronous: true
                        source: "file://" + modelData.filePath

                        // Tapped, it is taken off again.
                        MouseArea {
                            objectName: "takeOff"
                            anchors.fill: parent
                            onClicked: page.attachments = page.attachments.filter((a, i) => i !== attached.index)
                            Accessible.role: Accessible.Button
                            Accessible.name: qsTr("Remove %1").arg(attached.modelData.name)
                            Accessible.onPressAction: clicked(null)

                            Rectangle {
                                anchors.right: parent.right
                                width: 20 * page.u
                                height: width
                                color: Look.black

                                SableIcon {
                                    anchors.centerIn: parent
                                    name: "close"
                                    size: 14 * page.u
                                }
                            }
                        }
                    }
                }
            }
            Item {
                width: parent.width
                height: Math.max(48 * page.u, field.height + 16 * page.u)

                MouseArea {
                    objectName: "attach"
                    anchors.bottom: parent.bottom
                    width: 48 * page.u
                    height: 48 * page.u
                    onClicked: page.attach()
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("Attach a picture")
                    Accessible.onPressAction: clicked(null)

                    SableIcon {
                        anchors.centerIn: parent
                        name: "attach"
                        size: 23 * page.u
                    }
                }
                Flickable {
                    id: field

                    x: 48 * page.u
                    width: parent.width - x - 56 * page.u - simButton.space
                    height: Math.min(input.implicitHeight, 88 * page.u)
                    anchors.verticalCenter: parent.verticalCenter
                    contentHeight: input.implicitHeight
                    contentWidth: width
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    TextEdit {
                        id: input

                        objectName: "input"
                        width: field.width
                        height: Math.max(implicitHeight, field.height)
                        wrapMode: TextEdit.Wrap
                        textFormat: TextEdit.PlainText
                        color: Look.ink
                        selectionColor: Look.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 17 * page.u
                        Accessible.role: Accessible.EditableText
                        Accessible.name: qsTr("Message")
                        onTextChanged: page.app.setDraft(page.conversation.id, text)
                        onCursorRectangleChanged: {
                            if (cursorRectangle.y < field.contentY)
                                field.contentY = cursorRectangle.y;
                            else if (cursorRectangle.y + cursorRectangle.height > field.contentY + field.height)
                                field.contentY = cursorRectangle.y + cursorRectangle.height - field.height;
                        }
                        Keys.onPressed: event => {
                            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & (Qt.ShiftModifier | Qt.AltModifier))) {
                                event.accepted = true;
                                if (!event.isAutoRepeat)
                                    page.send();
                            } else if (event.key === Qt.Key_Up && cursorRectangle.y < cursorRectangle.height) {
                                event.accepted = true;
                                page.enterList();
                            }
                        }

                        Text {
                            visible: input.text === "" && input.preeditText === ""
                            text: qsTr("Write a message")
                            color: Look.muted
                            font: input.font
                        }
                    }
                }
                Text {
                    readonly property var sms: Logic.smsLength(input.text)

                    objectName: "count"
                    anchors.right: parent.right
                    anchors.rightMargin: 60 * page.u + simButton.space
                    anchors.bottom: parent.bottom
                    visible: page.attachments.length > 0 || sms.parts > 1 || sms.limit - sms.used <= 20
                    text: page.attachments.length > 0 ? qsTr("MMS") : sms.parts > 1 ? qsTr("%1 texts").arg(sms.parts) : sms.limit - sms.used
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 11 * page.u
                }
                MouseArea {
                    id: simButton

                    readonly property real space: visible ? width : 0

                    objectName: "simButton"
                    anchors.right: parent.right
                    anchors.rightMargin: 56 * page.u
                    anchors.bottom: parent.bottom
                    width: 54 * page.u
                    height: 48 * page.u
                    visible: page.twoSims
                    onClicked: page.switchSim()
                    Accessible.role: Accessible.Button
                    Accessible.name: page.sim === 0 ? qsTr("Choose a SIM") : qsTr("Send with %1").arg(Sims.name(Telephony.sims, page.sim))
                    Accessible.onPressAction: clicked(null)

                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width - 4 * page.u
                        height: 30 * page.u
                        color: simButton.pressed ? Look.line : "transparent"
                        border.width: Math.max(1, page.u)
                        border.color: Look.outline
                    }
                    Text {
                        anchors.centerIn: parent
                        text: page.sim === 0 ? qsTr("Ask") : Sims.tag(Telephony.sims, page.sim)
                        width: Math.min(implicitWidth, parent.width - 10 * page.u)
                        elide: Text.ElideRight
                        color: Sims.color(Telephony.sims, page.sim, Look.ink)
                        font.family: Theme.fontFamily
                        font.pixelSize: 14 * page.u
                    }
                }
                MouseArea {
                    objectName: "send"
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    width: 56 * page.u
                    height: 48 * page.u
                    enabled: page.canSend
                    onClicked: page.send()
                    onPressAndHold: page.askWhen()
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("Send")
                    Accessible.onPressAction: clicked(null)

                    Rectangle {
                        anchors.centerIn: parent
                        width: 38 * page.u
                        height: width
                        radius: width / 2
                        color: page.canSend ? Look.accent : Look.line

                        SableIcon {
                            anchors.centerIn: parent
                            name: "send"
                            size: 21 * page.u
                            color: page.canSend ? Look.black : Look.muted
                        }
                    }
                }
            }
        }
    }

    Component {
        id: picker

        ImagePickerPage {
            onSelectedContentPropertiesChanged: page.attachments = page.attachments.concat([
                {
                    contentType: selectedContentProperties.mimeType,
                    filePath: selectedContentProperties.filePath,
                    name: selectedContentProperties.fileName
                }
            ])
        }
    }
    Component {
        id: picture

        Page {
            property alias source: shown.source

            objectName: "picturePage"
            allowedOrientations: Orientation.All
            showNavigationIndicator: false

            Rectangle {
                anchors.fill: parent
                color: Look.black
            }
            Image {
                id: shown

                anchors.fill: parent
                fillMode: Image.PreserveAspectFit
                asynchronous: true
            }
        }
    }
}
