pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../MailLogic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// A folder's messages, newest first. Each action has its letter, as on a
// BlackBerry: C composes, S searches, R, L and F answer, D deletes, U is
// read or unread (also Z), T and B go to the top and the bottom.
SablePage {
    id: page

    property var app
    readonly property var mail: app.mail
    readonly property string syncState: app.serviceAvailable ? mail.syncState : ""
    readonly property int count: app.hasAccount ? messages.items.count : 0
    readonly property bool syncing: app.hasAccount && syncState === "syncing"
    readonly property bool waiting: app.hasAccount && count === 0 && syncState !== "idle" && syncState !== "error"
    // Past this the server isn't answering: say so.
    property bool timedOut: false
    readonly property bool loading: waiting && !timedOut
    readonly property bool syncFailed: app.hasAccount && (syncState === "error" || (waiting && timedOut))
    readonly property string query: search.text.trim()
    readonly property var focused: list.activeFocus ? list.currentItem : null

    objectName: "inboxPage"
    onSyncStateChanged: timedOut = false
    onQueryChanged: refilter()

    function refilter() {
        for (let i = 0; i < messages.items.count; ++i) {
            const entry = messages.items.get(i);
            entry.inMatches = Logic.matchesMessage(entry.model, query);
        }
    }

    // As EmailApp asks once a message was moved from its own page.
    function remorseMove(kind) {
        remorse.execute(kind === "archive" ? qsTr("Archiving") : qsTr("Deleting"), () => page.app.commitPendingMove());
    }

    function enterList() {
        if (list.count === 0)
            return;
        if (list.currentIndex < 0)
            list.currentIndex = 0;
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    function go(index) {
        if (list.count === 0)
            return;
        list.currentIndex = Math.max(0, Math.min(list.count - 1, index));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        enterList();
    }

    function sync() {
        timedOut = false;
        if (app.hasAccount)
            mail.refresh();
    }

    function toggleRead(item) {
        mail.markAsRead(item.messageId, item.unread);
    }

    function folders() {
        pageStack.push(Qt.resolvedUrl("FoldersPage.qml"), {
            app: app
        });
    }

    function rowMenu(item) {
        const id = item.messageId;
        const waits = app.folderKind === "outbox";
        menu.show(item.title, [
            {
                icon: "mail",
                name: qsTr("Open"),
                act: () => page.app.openMessage(id)
            },
            waits ? null : {
                icon: item.unread ? "read" : "unread",
                name: item.unread ? qsTr("Mark as read") : qsTr("Mark as unread"),
                key: "Z",
                act: () => page.toggleRead(item)
            },
            {
                icon: "reply",
                name: qsTr("Reply"),
                key: "R",
                act: () => page.app.answer(id, "reply")
            },
            {
                icon: "reply-all",
                name: qsTr("Reply all"),
                key: "L",
                act: () => page.app.answer(id, "replyAll")
            },
            {
                icon: "forward",
                name: qsTr("Forward"),
                key: "F",
                act: () => page.app.answer(id, "forward")
            },
            waits ? null : {
                icon: "archive",
                name: qsTr("Archive"),
                key: "V",
                act: () => page.app.requestMove(id, "archive")
            }, waits ? null : {
                icon: "delete",
                name: qsTr("Delete"),
                key: "D",
                act: () => page.app.requestMove(id, "trash")
            }]);
    }

    function mainMenu() {
        menu.show("", [app.hasAccount ? {
                icon: "edit",
                name: qsTr("Compose"),
                key: "C",
                act: () => page.app.compose()
            } : null, app.hasAccount ? {
                icon: "refresh",
                name: qsTr("Check for mail"),
                key: "H",
                act: () => page.sync()
            } : null, app.hasAccount ? {
                icon: "folder",
                name: qsTr("Folders and accounts"),
                key: "Q",
                act: () => page.folders()
            } : null, app.drafts.length > 0 ? {
                icon: "edit",
                name: qsTr("Drafts (%1)").arg(app.drafts.length),
                act: () => page.app.continueDraft()
            } : null, app.hasAccount && count > 0 ? {
                icon: "read",
                name: qsTr("Mark all as read"),
                act: () => page.readAll()
            } : null, app.serviceAvailable ? {
                icon: "add",
                name: qsTr("Add an account"),
                act: () => page.app.addAccount()
            } : null]);
    }

    function readAll() {
        const ids = [];
        for (let i = 0; i < messages.items.count; ++i) {
            const m = messages.items.get(i).model;
            if (m.unread)
                ids.push(String(m.messageId));
        }
        ids.forEach(id => mail.markAsRead(id, true));
    }

    keyed: event => {
        const item = focused;
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.GroupSwitchModifier))
            return false;
        switch (event.key) {
        case Qt.Key_Down:
            if (list.activeFocus)
                return false;
            enterList();
            return true;
        case Qt.Key_Menu:
            if (item)
                rowMenu(item);
            else
                mainMenu();
            return true;
        }
        if (event.isAutoRepeat || !app.hasAccount)
            return false;
        switch (event.key) {
        case Qt.Key_C:
            app.compose();
            return true;
        case Qt.Key_Slash:
        case Qt.Key_S:
            search.start("");
            return true;
        case Qt.Key_H:
            sync();
            return true;
        case Qt.Key_Q:
            folders();
            return true;
        case Qt.Key_J:
        case Qt.Key_N:
            go(list.currentIndex + 1);
            return true;
        case Qt.Key_K:
        case Qt.Key_P:
            go(list.currentIndex - 1);
            return true;
        case Qt.Key_Space:
            go(list.currentIndex + (event.modifiers & Qt.ShiftModifier ? -1 : 1) * Math.max(1, Math.floor(list.height / Math.max(1, list.currentItem ? list.currentItem.height : list.height))));
            return true;
        case Qt.Key_T:
            go(0);
            return true;
        case Qt.Key_B:
            go(list.count - 1);
            return true;
        }
        if (!item)
            return false;
        switch (event.key) {
        case Qt.Key_A:
            app.openMessage(item.messageId);
            return true;
        case Qt.Key_R:
            app.answer(item.messageId, "reply");
            return true;
        case Qt.Key_L:
            app.answer(item.messageId, "replyAll");
            return true;
        case Qt.Key_F:
            app.answer(item.messageId, "forward");
            return true;
        case Qt.Key_U:
        case Qt.Key_Z:
            toggleRead(item);
            return true;
        case Qt.Key_V:
            app.requestMove(item.messageId, "archive");
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            app.requestMove(item.messageId, "trash");
            return true;
        }
        return false;
    }

    Timer {
        objectName: "syncTimeout"
        interval: 15000
        running: page.loading
        onTriggered: page.timedOut = true
    }
    RemorsePopup {
        id: remorse

        objectName: "remorse"
        onCanceled: page.app.cancelPendingMove()
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: !page.app.hasAccount ? qsTr("Mail") : page.mail.currentFolderName || qsTr("Inbox")
        note: !page.app.hasAccount ? "" : page.syncing ? qsTr("Checking…") : page.mail.accountList.length > 1 ? page.mail.currentAccountName : page.mail.unreadCount > 0 ? qsTr("%1 unread").arg(page.mail.unreadCount) : ""
        icon: page.app.hasAccount ? "down" : ""
        iconName: qsTr("Folders and accounts")
        onIconClicked: page.folders()
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Search mail")
        onTextChanged: list.currentIndex = -1
        onEntered: page.enterList()
        onClosed: page.forceActiveFocus()
    }
    Text {
        id: trouble

        objectName: "syncError"
        anchors.top: search.bottom
        x: 16 * page.u
        width: parent.width - 2 * x
        height: visible ? implicitHeight : 0
        topPadding: 6 * page.u
        bottomPadding: 6 * page.u
        visible: page.syncFailed && page.count > 0
        text: qsTr("Couldn't check for new mail. Press H to try again.")
        wrapMode: Text.Wrap
        color: Look.alert
        font.family: Theme.fontFamily
        font.pixelSize: 14 * page.u
    }

    DelegateModel {
        id: messages

        model: page.app.hasAccount ? page.mail.messages : null
        groups: DelegateModelGroup {
            name: "matches"
        }
        filterOnGroup: page.query === "" ? "items" : "matches"
        items.onCountChanged: page.refilter()
        delegate: MailRow {
            id: item

            required property var model
            readonly property string messageId: String(model.messageId)

            objectName: "message-" + messageId
            width: ListView.view ? ListView.view.width : 0
            hidden: messageId === page.app.pendingMoveId
            u: page.u
            contentHeight: 66 * u
            title: model.from || qsTr("(No sender)")
            detail: model.subject || qsTr("(No subject)")
            trailing: model.timestamp || ""
            unread: model.unread === true
            attachment: model.hasAttachment == true
            onClicked: page.app.openMessage(messageId)
            onMenuRequested: page.rowMenu(item)
        }
    }

    Item {
        anchors {
            top: trouble.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "messageView"
            anchors.fill: parent
            model: messages
            currentIndex: -1

            VerticalScrollDecorator {}
        }
        EmptyNote {
            objectName: "placeholder"
            u: page.u
            visible: list.count === 0
            title: page.loading ? qsTr("Checking for mail") : page.query !== "" && page.count > 0 ? qsTr("Nothing found") : !page.app.serviceAvailable ? qsTr("Mail isn't available") : !page.app.hasAccount ? qsTr("No mail account yet") : page.syncFailed ? qsTr("Couldn't load your mail") : page.app.folderKind === "outbox" ? qsTr("Nothing waits to be sent") : qsTr("No messages")
            text: page.loading || (page.query !== "" && page.count > 0) ? "" : !page.app.serviceAvailable ? qsTr("Close Mail and open it again. If that doesn't help, restart the phone.") : !page.app.hasAccount ? qsTr("Press Enter to add one: Gmail, Yahoo, iCloud, or any with IMAP or POP.") : page.syncFailed ? qsTr("Check the connection, then press H to try again.") : ""
        }
    }
    // Enter, with nothing to open yet, starts the first account.
    Keys.onReturnPressed: event => {
        event.accepted = app.serviceAvailable && !app.hasAccount;
        if (event.accepted)
            app.addAccount();
    }

    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "inbox",
                icon: "inbox",
                name: qsTr("Inbox"),
                on: page.app.folderKind === "inbox"
            },
            {
                id: "new",
                icon: page.app.hasAccount ? "edit" : "add",
                name: page.app.hasAccount ? qsTr("Compose") : qsTr("Add an account"),
                main: true
            },
            {
                id: "search",
                icon: "search",
                name: qsTr("Search"),
                off: page.count === 0
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "new")
                page.app.hasAccount ? page.app.compose() : page.app.addAccount();
            else if (id === "search")
                search.start("");
            else if (id === "menu")
                page.mainMenu();
            else
                page.app.openInbox();
        }
    }
}
