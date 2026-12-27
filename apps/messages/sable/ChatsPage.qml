pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../MessagesLogic.js" as Logic
import "Chats.js" as Chats
import "ui"
import "ui/Look.js" as Look
import "ui/Sims.js" as Sims

// The conversations, newest first. Typing searches them and the contacts;
// blocked senders have a view of their own.
SablePage {
    id: page

    property var desk
    readonly property var app: desk.host
    property string view: "chats"
    // The SIM whose chats are listed, 0 for both; a search looks through all.
    property int simShown: 0
    readonly property bool twoSims: Telephony.sims.length > 1
    readonly property var rows: Chats.rows({
        conversations: !twoSims || simShown === 0 || search.text.trim() !== "" ? app.conversations : app.conversations.filter(c => c.sim === simShown),
        contacts: desk.contacts,
        pinnedIds: app.pinnedIds,
        archivedIds: app.archivedIds
    }, desk.names, view, search.text, desk.rules.isBlocked)
    readonly property int unread: Logic.unreadTotal(app.conversations.filter(c => !desk.rules.isBlocked(c.contactNumber)))

    objectName: "chatsPage"

    function show(id) {
        search.clear();
        view = id;
        list.currentIndex = -1;
        list.positionViewAtBeginning();
        page.forceActiveFocus();
    }

    function enterList() {
        if (list.count === 0)
            return;
        if (list.currentIndex < 0)
            list.currentIndex = 0;
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    function open(row) {
        if (row.conversation)
            app.openConversation(row.conversation);
        else
            app.openConversation(app.conversationFor(row.number, row.name));
    }

    function remove(row) {
        const id = row.conversation.id;
        remorse.execute(qsTr("Deleting %1").arg(row.name), () => app.deleteConversation(id));
    }

    function rowMenu(row) {
        const c = row.conversation;
        menu.show(row.name, [
            {
                icon: "message",
                name: qsTr("Open"),
                act: () => open(row)
            },
            c && c.unreadCount > 0 ? {
                icon: "read",
                name: qsTr("Mark as read"),
                act: () => Sms.markAsRead(c.id)
            } : null, c && view !== "blocked" ? {
                icon: row.pinned ? "unpin" : "pin",
                name: row.pinned ? qsTr("Unpin") : qsTr("Pin to the top"),
                act: () => app.setPinned(c.id, !row.pinned)
            } : null, c && row.view !== "blocked" ? {
                icon: row.view === "archive" ? "message" : "archive",
                name: row.view === "archive" ? qsTr("Move to chats") : qsTr("Archive"),
                act: () => app.setArchived(c.id, row.view !== "archive")
            } : null].concat(desk.numberActions(row.number, row.name), c ? [
            {
                icon: "delete",
                name: qsTr("Delete"),
                act: () => remove(row)
            }
        ] : []));
    }

    function mainMenu() {
        const waiting = app.conversations.filter(c => c.unreadCount > 0);
        menu.show("", [
            {
                icon: "edit",
                name: qsTr("New message"),
                act: () => app.newMessage()
            },
            {
                icon: "search",
                name: qsTr("Search"),
                act: () => search.start("")
            },
            waiting.length > 0 ? {
                icon: "read",
                name: qsTr("Mark all as read"),
                act: () => waiting.forEach(c => Sms.markAsRead(c.id))
            } : null,
            {
                icon: "archive",
                name: qsTr("Archive"),
                act: () => show("archive")
            },
            {
                icon: "block",
                name: qsTr("Blocked senders"),
                act: () => show("blocked")
            },
            twoSims ? {
                icon: "message",
                name: qsTr("Show chats of"),
                act: () => menu.show(qsTr("Show chats of"), Sims.filters(Telephony.sims).map(f => ({
                                icon: "message",
                                name: f.name,
                                key: Number(f.id) === simShown ? qsTr("Now") : "",
                                act: () => simShown = Number(f.id)
                            })))
            } : null, Telephony.sims.length > 1 ? {
                icon: "message",
                name: qsTr("SIM for texts"),
                act: () => menu.show(qsTr("SIM for texts"), Sims.defaults(Telephony.sims, "message", Telephony.textsSim, slot => Telephony.chooseSim(slot)))
            } : null]);
    }

    RemorsePopup {
        id: remorse
    }

    keyed: event => {
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        if (event.modifiers & Qt.ControlModifier) {
            if (event.key !== Qt.Key_N)
                return false;
            app.newMessage();
            return true;
        }
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            show(view === "chats" ? "archive" : "chats");
            return true;
        case Qt.Key_Menu:
            if (row)
                rowMenu(row);
            else
                mainMenu();
            return true;
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            if (!row || !row.conversation || event.isAutoRepeat)
                return false;
            remove(row);
            return true;
        case Qt.Key_Down:
            if (list.activeFocus)
                return false;
            enterList();
            return true;
        }
        if (!event.isAutoRepeat && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.view === "archive" ? qsTr("Archive") : page.view === "blocked" ? qsTr("Blocked senders") : qsTr("Messages")
        icon: "search"
        iconName: qsTr("Search")
        onIconClicked: search.start("")
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Name, number or words")
        onTextChanged: list.currentIndex = -1
        onEntered: page.enterList()
        onClosed: page.forceActiveFocus()
    }
    TabRow {
        id: simTabs

        objectName: "simTabs"
        anchors.top: search.bottom
        width: parent.width
        u: page.u
        visible: page.twoSims && search.text.trim() === ""
        height: visible ? 36 * u : 0
        names: Sims.filters(Telephony.sims)
        current: String(page.simShown)
        onPicked: id => {
            page.simShown = Number(id);
            list.currentIndex = -1;
            page.forceActiveFocus();
        }
    }
    Item {
        anchors {
            top: simTabs.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "chats"
            anchors.fill: parent
            model: page.rows
            currentIndex: -1
            section.property: "section"
            section.delegate: ListHeading {
                required property string section

                u: page.u
                height: section === "" ? 0 : 26 * u
                visible: section !== ""
                text: qsTr("Contacts")
            }
            delegate: ChatRow {
                required property var modelData
                readonly property var talk: modelData.conversation || null
                readonly property string draft: talk && page.app.drafts[talk.id] || ""

                objectName: "chatRow"
                width: list.width
                u: page.u
                name: modelData.name
                pinned: modelData.pinned === true
                unread: talk !== null && talk.unreadCount > 0
                detail: !talk ? modelData.kind + "  " + Sms.formatNumber(modelData.number) : draft !== "" ? qsTr("Draft: %1").arg(draft) : (talk.lastMessage || "").replace(/\s+/g, " ")
                detailColor: draft !== "" ? Look.accent : unread ? Look.ink : Look.muted
                trailing: talk ? Chats.when(talk.lastTimestamp, new Date(), Qt.locale()) : ""
                onClicked: page.open(modelData)
                onMenuRequested: page.rowMenu(modelData)
            }

            VerticalScrollDecorator {}
        }
        EmptyNote {
            readonly property bool searching: search.text.trim() !== ""

            u: page.u
            visible: list.count === 0
            title: searching ? qsTr("Nothing found") : page.view === "archive" ? qsTr("The archive is empty") : page.view === "blocked" ? qsTr("Nobody is blocked here") : qsTr("No messages yet")
            text: searching ? "" : page.view === "archive" ? qsTr("Archive a chat from its menu. A new message brings it back.") : page.view === "blocked" ? qsTr("Chats with numbers you block move here, and make no sound.") : qsTr("Press Ctrl+N, or the button below.")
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
                id: "chats",
                icon: "message",
                name: qsTr("Chats"),
                on: page.view === "chats",
                count: page.view === "chats" ? 0 : page.unread
            },
            {
                id: "new",
                icon: "edit",
                name: qsTr("New message"),
                main: true
            },
            {
                id: "archive",
                icon: "archive",
                name: qsTr("Archive"),
                on: page.view === "archive"
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "new")
                page.app.newMessage();
            else if (id === "menu")
                page.mainMenu();
            else
                page.show(id);
        }
    }
}
