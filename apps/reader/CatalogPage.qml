pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// A page of an online catalog, or with no address the catalogs themselves.
// Typing searches it; Enter opens a book or another page.
SablePage {
    id: page

    property var app
    property string url
    property string name
    // Looked for here rather than all there is at `url`.
    property string sought
    // The entries of a page that is no catalog's: Wikisource's languages.
    property var fixed: null
    property string searchAt
    property string next
    property var entries: []
    property bool busy: false
    property bool adding: false
    property string problem
    readonly property bool home: url === "" && sought === "" && !fixed
    readonly property var rows: {
        if (fixed)
            return fixed;
        if (!home)
            return next === "" ? entries : entries.concat([
                {
                    more: true,
                    title: busy ? qsTr("Loading…") : qsTr("More")
                }
            ]);
        return [Object.assign({
                about: qsTr("Over 70,000 free classics")
            }, Reading.GUTENBERG), Reading.STANDARD, Reading.MANYBOOKS,
            {
                title: qsTr("Wikisource"),
                about: qsTr("Books in Hindi, Gujarati, Tamil and nine more languages of India"),
                fixed: Reading.wikisources()
            }
        ].concat(app.catalogs.map(c => Object.assign({
                about: c.url,
                own: true
            }, c)));
    }

    objectName: "catalogPage"
    steps: true
    Component.onCompleted: {
        if (sought !== "")
            ask("SearchCatalog", "ss", [searchAt, sought]);
        else if (url !== "")
            ask("Catalog", "s", [url]);
    }
    onStatusChanged: if (status === PageStatus.Active) {
        Qt.callLater(goOn);
        if (!list.activeFocus)
            focusRow(Math.max(0, list.currentIndex));
    }

    function reason(name, words) {
        return String(words || name || qsTr("There is no connection."));
    }

    function ask(method, types, values, added) {
        busy = true;
        problem = "";
        app.service.ask(method, types, values, json => {
            const found = JSON.parse(json);
            busy = false;
            next = found.next;
            if (searchAt === "" && found.search)
                searchAt = found.search;
            if (!name)
                name = found.title;
            const at = entries.length;
            entries = entries.concat(found.entries);
            Qt.callLater(goOn);
            if (status === PageStatus.Active && !search.shown)
                Qt.callLater(() => focusRow(at));
        }, (name, words) => {
            busy = false;
            problem = reason(name, words);
        });
    }

    function focusRow(index) {
        if (list.count === 0)
            return page.forceActiveFocus();
        list.currentIndex = Math.min(list.count - 1, index);
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        list.forceLayout();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    function open(entry) {
        if (entry.more) {
            if (!busy)
                ask("Catalog", "s", [next]);
            return;
        }
        const mine = owned(entry);
        if (mine)
            app.openBook(mine.path);
        else if (entry.files && entry.files.length > 0)
            pageStack.push(Qt.resolvedUrl("OfferPage.qml"), {
                app: app,
                book: entry
            });
        else
            pageStack.push(Qt.resolvedUrl("CatalogPage.qml"), {
                app: app,
                url: entry.page || entry.url || "",
                fixed: entry.fixed || null,
                name: entry.title,
                searchAt: entry.search || searchAt
            });
    }

    // The shelf's copy of a catalog's book, or null.
    function owned(entry) {
        return entry.files && entry.files.length > 0 ? Reading.owned(app.books, entry) : null;
    }

    // A page that is all about one book gives way to that book.
    function goOn() {
        if (status === PageStatus.Active && !home && !fixed && next === "" && entries.length === 1 && entries[0].files.length > 0)
            pageStack.replace(Qt.resolvedUrl("OfferPage.qml"), {
                app: app,
                book: entries[0]
            });
    }

    function find() {
        const words = search.text.trim();
        if (words === "")
            return;
        search.clear();
        pageStack.push(Qt.resolvedUrl("CatalogPage.qml"), {
            app: app,
            name: words,
            sought: words,
            searchAt: searchAt
        });
    }

    // The catalog at an address, once it answers as one.
    function add() {
        let at = address.text.trim();
        if (at === "" || busy)
            return;
        if (!/^https?:\/\//.test(at))
            at = "https://" + at;
        busy = true;
        problem = "";
        app.service.ask("Catalog", "s", [at], json => {
            busy = false;
            adding = false;
            keep(app.catalogs.filter(c => c.url !== at).concat([
                {
                    title: JSON.parse(json).title || at,
                    url: at
                }
            ]));
            address.text = "";
            Qt.callLater(() => focusRow(list.count - 1));
        }, (name, words) => {
            busy = false;
            problem = reason(name, words);
        });
    }

    function keep(all) {
        app.catalogStore.value = JSON.stringify(all);
    }

    function startAdding() {
        adding = true;
        address.forceActiveFocus();
    }

    function remove(entry) {
        const at = list.currentIndex;
        keep(app.catalogs.filter(c => c.url !== entry.url));
        Qt.callLater(() => focusRow(Math.max(0, at - 1)));
    }

    keyed: event => {
        const row = list.currentIndex >= 0 ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Up:
            focusRow(Math.max(0, list.currentIndex + (!list.activeFocus ? 0 : event.key === Qt.Key_Down ? 1 : -1)));
            return true;
        case Qt.Key_Escape:
            if (adding) {
                adding = false;
                focusRow(0);
                return true;
            }
            return false;
        }
        if (event.isAutoRepeat || event.modifiers & Qt.ControlModifier)
            return false;
        if (home) {
            if (event.key === Qt.Key_N || event.key === Qt.Key_A)
                startAdding();
            else if ((event.key === Qt.Key_D || event.key === Qt.Key_Backspace) && row && row.own)
                remove(row);
            else
                return false;
            return true;
        }
        if (searchAt !== "" && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.home ? qsTr("Catalogs") : page.name
        note: page.busy ? qsTr("Loading…") : ""
        icon: page.home ? "add" : page.searchAt !== "" ? "search" : ""
        iconName: page.home ? qsTr("Add a catalog") : qsTr("Search")
        onIconClicked: {
            if (page.home)
                page.startAdding();
            else
                search.start("");
        }
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Title or author, then Enter")
        onEntered: page.find()
        onClosed: page.focusRow(0)
    }
    Field {
        id: address

        objectName: "address"
        anchors.top: search.bottom
        width: parent.width
        height: visible ? implicitHeight : 0
        visible: page.adding
        u: page.u
        label: qsTr("The catalog's address (OPDS)")
        hint: "books.example.org/opds" // i18n: literal
        input.inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        onEntered: page.add()
    }
    Item {
        anchors {
            top: address.bottom
            bottom: hint.top
        }
        width: parent.width
        clip: true

        ListView {
            id: list

            objectName: "entries"
            anchors.fill: parent
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationEnabled: false
            highlightMoveDuration: 0
            currentIndex: -1
            model: page.rows
            delegate: ListRow {
                id: row

                required property var modelData
                required property int index
                readonly property bool book: !!modelData.files && modelData.files.length > 0
                readonly property bool mine: page.owned(modelData) !== null

                objectName: "entryRow"
                width: list.width
                contentHeight: (book ? 72 : 56) * page.u
                u: page.u
                lead: book ? 64 : 16
                title: modelData.title
                titleColor: modelData.more ? Look.accent : Look.ink
                detail: modelData.author || (modelData.about || "").split("\n")[0]
                mark: mine ? "books" : ""
                trailing: mine ? qsTr("Read") : ""
                trailingColor: Look.accent
                onClicked: {
                    list.currentIndex = index;
                    page.open(modelData);
                }

                BookCover {
                    x: 12 * page.u
                    y: 6 * page.u
                    width: 40 * page.u
                    height: row.contentHeight - 2 * y
                    visible: row.book
                    u: page.u
                    book: row.book ? row.modelData : ({})
                }
            }
        }
        EmptyNote {
            u: page.u
            visible: page.problem !== "" || (!page.home && !page.fixed && !page.busy && list.count === 0)
            title: page.problem !== "" ? qsTr("The catalog did not answer") : qsTr("Nothing found")
            text: page.problem
        }
    }
    Text {
        id: hint

        anchors.bottom: parent.bottom
        width: parent.width
        height: 24 * page.u
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: page.adding ? qsTr("Enter add · Back leave it") : page.home ? qsTr("Enter open · N add a catalog · D remove yours") : page.searchAt !== "" ? qsTr("Type to search · Enter open") : qsTr("Enter open")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }
}
