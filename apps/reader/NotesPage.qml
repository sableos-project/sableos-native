pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// What was highlighted in all books, the newest first. Typing looks for
// words in it, Left and Right go by kind, Enter opens the book there.
SablePage {
    id: page

    property var app
    property string kind // "" for all
    readonly property var all: app.books.reduce((all, book) => all.concat((book.notes || []).map(note => ({
                    note: note,
                    book: book
                }))), []).sort((a, b) => b.note.made - a.note.made)
    readonly property var rows: {
        const wanted = search.text.trim().toLowerCase().split(/\s+/).filter(w => w);
        return all.filter(r => (kind === "" || Reading.kindOf(r.note.kind).id === kind) && wanted.every(w => [r.note.text, r.note.note, r.book.title].join(" ").toLowerCase().includes(w)));
    }

    objectName: "notesPage"
    steps: true
    onStatusChanged: if (status === PageStatus.Active)
        focusRow(Math.max(0, list.currentIndex))

    function focusRow(index) {
        if (list.count === 0)
            return page.forceActiveFocus();
        list.currentIndex = Math.max(0, Math.min(list.count - 1, index));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        list.forceLayout();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    function keep(row, change) {
        const next = row.book.notes.map(n => n === row.note ? change(n) : n).filter(n => n);
        app.service.ask("SetNotes", ["s", "s"], [row.book.path, JSON.stringify(next)], () => app.refresh());
    }

    function openRow(row) {
        menu.show(row.note.note || row.note.text.replace(/\s+/g, " "), [
            {
                icon: "open-book",
                name: qsTr("Open the book there"),
                act: () => app.openBook(row.book.path, row.note)
            },
            {
                icon: "note",
                name: row.note.note ? qsTr("Change the note") : qsTr("Add a note"),
                act: () => pageStack.push(Qt.resolvedUrl("NotePage.qml"), {
                        quote: row.note.text,
                        text: row.note.note,
                        done: text => keep(row, n => Object.assign({}, n, {
                                    note: text
                                }))
                    })
            },
            {
                icon: "copy",
                name: qsTr("Copy"),
                act: () => Clipboard.text = row.note.text
            },
            {
                icon: "delete",
                name: qsTr("Take the highlight off"),
                act: () => keep(row, () => null)
            }
        ]);
    }

    function step(by) {
        const all = tabs.names.map(n => n.id);
        kind = all[(all.indexOf(kind) + by + all.length) % all.length];
        Qt.callLater(() => focusRow(0));
    }

    keyed: event => {
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Up:
            focusRow(list.currentIndex + (!list.activeFocus ? 0 : event.key === Qt.Key_Down ? 1 : -1));
            return true;
        case Qt.Key_Left:
        case Qt.Key_Right:
            step(event.key === Qt.Key_Right ? 1 : -1);
            return true;
        case Qt.Key_Menu:
            if (row)
                openRow(row);
            return true;
        }
        if (!event.isAutoRepeat && !(event.modifiers & Qt.ControlModifier) && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Highlights")
        note: page.rows.length > 0 ? page.rows.length : ""
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Words, a note or a book")
        onEntered: page.focusRow(0)
        onClosed: page.focusRow(0)
    }
    TabRow {
        id: tabs

        objectName: "kinds"
        anchors.top: search.bottom
        width: parent.width
        u: page.u
        names: [
            {
                id: "",
                name: qsTr("All")
            }
        ].concat(Reading.kinds)
        current: page.kind
        onPicked: id => page.kind = id
    }
    ListView {
        id: list

        objectName: "notes"
        anchors {
            top: tabs.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: false
        highlightMoveDuration: 0
        currentIndex: -1
        model: page.rows
        delegate: ListRow {
            id: row

            required property var modelData
            required property int index

            objectName: "noteRow"
            width: list.width
            contentHeight: words.height + 20 * page.u
            u: page.u
            Accessible.name: modelData.note.text
            onClicked: page.app.openBook(modelData.book.path, modelData.note)
            onMenuRequested: page.openRow(modelData)

            Rectangle {
                x: 8 * page.u
                y: 10 * page.u
                width: 4 * page.u
                height: words.height
                color: Reading.kindOf(row.modelData.note.kind).color
            }
            Column {
                id: words

                x: 20 * page.u
                y: 10 * page.u
                width: parent.width - x - 16 * page.u
                spacing: 3 * page.u

                Line {
                    text: row.modelData.note.text.replace(/\s+/g, " ")
                    maximumLineCount: 3
                    color: Look.ink
                }
                Line {
                    visible: text !== ""
                    text: row.modelData.note.note
                    maximumLineCount: 3
                    color: Look.accent
                }
                Line {
                    text: row.modelData.book.title
                    maximumLineCount: 1
                    font.pixelSize: 13 * page.u
                }
            }
        }
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: page.all.length > 0 ? qsTr("Not found") : qsTr("Nothing highlighted yet")
        text: page.all.length > 0 ? "" : qsTr("In a book, hold a finger on a word, or press H, to choose words.")
    }

    component Line: Text {
        width: parent ? parent.width : 0
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 16 * page.u
    }
}
