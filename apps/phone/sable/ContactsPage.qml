pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "People.js" as People
import "ui"
import "ui/Look.js" as Look

// The address book, A to Z, with the letters down its right edge. Typing
// searches, holding a letter calls its speed dial.
SablePage {
    id: page

    property var desk
    readonly property var app: desk.host
    property bool favourites: false
    readonly property var rows: People.bookRows(desk.contacts, search.text, favourites, desk.byLast)
    readonly property var starts: People.letters(rows)

    objectName: "contactsPage"
    onStatusChanged: if (status === PageStatus.Active)
        app.requestContacts()

    function show(id) {
        favourites = id === "favourites";
        list.currentIndex = -1;
        list.positionViewAtBeginning();
        page.forceActiveFocus();
    }

    function jump(letter) {
        const row = People.rowFor(starts, strip.letters, letter);
        if (row < 0)
            return list.positionViewAtEnd();
        list.positionViewAtIndex(row, ListView.Beginning);
        list.currentIndex = row;
    }

    function enterList() {
        if (list.count === 0)
            return;
        if (list.currentIndex < 0)
            list.currentIndex = 0;
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    function mainMenu() {
        menu.show("", [
            {
                icon: "add-person",
                name: qsTr("New contact"),
                act: () => desk.edit()
            },
            {
                icon: "letters",
                name: desk.byLast ? qsTr("List by first name") : qsTr("List by last name"),
                act: () => desk.setByLast(!desk.byLast)
            },
            {
                icon: "copy",
                name: qsTr("Merge duplicates"),
                act: () => desk.page("MergePage.qml")
            },
            // Contacts reads files, Phone does not.
            app.files ? {
                icon: "folder",
                name: qsTr("Import from a file"),
                act: () => desk.page("ImportPage.qml")
            } : null,
            {
                icon: "speed",
                name: qsTr("Speed dial"),
                act: () => desk.page("SpeedDialPage.qml")
            },
            {
                icon: "block",
                name: qsTr("Blocked callers"),
                act: () => desk.page("RulesPage.qml")
            },
            {
                icon: "bell",
                name: qsTr("Ringtones"),
                act: () => desk.page("RingsPage.qml")
            },
            {
                icon: "call",
                name: qsTr("Phone"),
                act: () => Navigation.launchAppWithRoute("phone", "history", "{}")
            }
        ]);
    }

    keyed: event => {
        if (event.modifiers & Qt.ControlModifier) {
            if (event.key !== Qt.Key_N)
                return false;
            desk.edit();
            return true;
        }
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            show(favourites ? "all" : "favourites");
            return true;
        case Qt.Key_Menu:
            if (list.activeFocus && rows[list.currentIndex])
                menu.show(rows[list.currentIndex].contact.name, desk.personActions(rows[list.currentIndex].contact));
            else
                mainMenu();
            return true;
        case Qt.Key_Down:
            if (list.activeFocus)
                return false;
            enterList();
            return true;
        }
        if (event.isAutoRepeat)
            return search.hold(event);
        if (/^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.favourites ? qsTr("Favourites") : qsTr("Contacts")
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
        prompt: qsTr("Name or number")
        onTextChanged: list.currentIndex = -1
        onHeld: letter => {
            page.forceActiveFocus();
            page.desk.speedDial(letter);
        }
        onEntered: page.enterList()
        onClosed: page.forceActiveFocus()
    }
    Item {
        anchors {
            top: search.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "people"
            anchors.fill: parent
            anchors.rightMargin: strip.visible ? strip.width : 0
            model: page.rows
            currentIndex: -1
            section.property: "section"
            section.delegate: ListHeading {
                required property string section

                u: page.u
                text: section
            }
            delegate: PersonRow {
                required property var modelData

                objectName: "personRow"
                width: list.width
                u: page.u
                contact: modelData.contact
                name: modelData.name
                onClicked: page.desk.openPerson(contact)
                onMenuRequested: page.menu.show(contact.name, page.desk.personActions(contact))
            }
        }
        AlphaStrip {
            id: strip

            objectName: "strip"
            anchors.right: parent.right
            y: 3 * page.u
            height: parent.height - 2 * y
            // Of no use to a handful, and a search needs none.
            visible: search.text === "" && list.contentHeight > list.height
            u: page.u
            starts: page.starts
            current: {
                const row = page.rows[Math.max(0, list.indexAt(1, list.contentY + 40 * page.u))];
                return row ? row.section : "";
            }
            onPicked: letter => page.jump(letter)
        }
        EmptyNote {
            u: page.u
            visible: list.count === 0
            title: !page.app.hasContactsPermission ? qsTr("Contacts access is off") : search.text !== "" ? qsTr("Nobody found") : page.favourites ? qsTr("No favourites yet") : qsTr("No contacts yet")
            text: !page.app.hasContactsPermission ? qsTr("Allow it in Settings, under this app.") : search.text !== "" ? "" : page.favourites ? qsTr("Press F on a person's page.") : qsTr("Press Ctrl+N, or the button below.")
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
                id: "all",
                icon: "book",
                name: qsTr("All"),
                on: !page.favourites
            },
            {
                id: "new",
                icon: "add-person",
                name: qsTr("New contact"),
                main: true
            },
            {
                id: "favourites",
                icon: "favourite",
                name: qsTr("Favourites"),
                on: page.favourites
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "new")
                page.desk.edit();
            else if (id === "menu")
                page.mainMenu();
            else
                page.show(id);
        }
    }
}
