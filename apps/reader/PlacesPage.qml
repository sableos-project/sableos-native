pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// Places in the open book: its contents, the bookmarks, the highlights, or
// what a search found. Enter goes there.
SablePage {
    id: page

    property var reader
    property string view: "contents"
    property var hits: null
    property bool busy: false
    readonly property var book: reader.book || ({
            contents: [],
            sizes: []
        })
    readonly property int here: Reading.heading(book.contents, reader.chapter)
    readonly property var rows: {
        const under = n => {
            const at = Reading.heading(book.contents, n);
            return at >= 0 ? book.contents[at].title : "";
        };
        if (view === "contents")
            return book.contents.map((entry, i) => ({
                        title: entry.title,
                        detail: "",
                        depth: entry.depth,
                        far: Reading.percent(Reading.progress(book.sizes, entry.chapter, 0)),
                        at: entry
                    }));
        if (view === "marks")
            return reader.marks.map(mark => ({
                        title: mark.text || qsTr("Page %1").arg(mark.chapter + 1),
                        detail: under(mark.chapter),
                        depth: 0,
                        far: Reading.percent(Reading.progress(book.sizes, mark.chapter, 0)),
                        at: mark
                    }));
        if (view === "notes")
            return reader.notes.map(note => ({
                        title: note.text.replace(/\s+/g, " "),
                        detail: note.note || under(note.chapter),
                        depth: 0,
                        far: Reading.kindOf(note.kind).name,
                        color: Reading.kindOf(note.kind).color,
                        at: note
                    }));
        return (hits || []).map(hit => ({
                    title: hit.text,
                    detail: under(hit.chapter),
                    depth: 0,
                    far: "",
                    at: Object.assign({
                        found: true
                    }, hit)
                }));
    }

    objectName: "placesPage"
    onStatusChanged: if (status === PageStatus.Active)
        show(view)

    function show(id) {
        view = id;
        if (id === "search" && !hits) {
            words.forceActiveFocus();
            return;
        }
        focusRow(id === "contents" ? Math.max(0, here) : 0);
    }

    function focusRow(index) {
        if (list.count === 0)
            return page.forceActiveFocus();
        list.currentIndex = index;
        list.positionViewAtIndex(index, ListView.Center);
        list.forceActiveFocus();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    function open(at) {
        reader.go(at.chapter, at);
        pageStack.pop();
    }

    function find() {
        if (words.text.trim() === "")
            return;
        busy = true;
        reader.app.service.ask("Search", ["s", "s"], [reader.path, words.text], json => {
            page.busy = false;
            page.hits = JSON.parse(json);
            page.focusRow(0);
        }, () => page.busy = false);
    }

    function step(by) {
        const all = bar.actions.map(a => a.id);
        show(all[(all.indexOf(view) + by + all.length) % all.length]);
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Left:
            step(-1);
            return true;
        case Qt.Key_Right:
            step(1);
            return true;
        case Qt.Key_S:
            view = "search";
            words.forceActiveFocus();
            return true;
        case Qt.Key_Up:
            if (view === "search") {
                words.forceActiveFocus();
                return true;
            }
            return false;
        case Qt.Key_Menu:
            if (view === "notes" && list.activeFocus && list.currentIndex >= 0) {
                const note = reader.notes[list.currentIndex];
                pageStack.pop();
                reader.openNote(note);
                return true;
            }
            return false;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (view === "notes" && list.activeFocus && list.currentIndex >= 0) {
                const at = list.currentIndex;
                reader.setNotes(reader.notes.filter((m, i) => i !== at));
                Qt.callLater(() => focusRow(Math.min(at, list.count - 1)));
                return true;
            }
            if (view === "marks" && list.activeFocus && list.currentIndex >= 0) {
                const at = list.currentIndex;
                reader.setMarks(reader.marks.filter((m, i) => i !== at));
                Qt.callLater(() => focusRow(Math.min(at, list.count - 1)));
                return true;
            }
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.book.title || ""
        note: page.view === "search" && page.hits ? (page.hits.length >= 200 ? qsTr("The first 200") : page.hits.length) : ""
    }
    Field {
        id: words

        objectName: "words"
        anchors.top: title.bottom
        width: parent.width
        height: visible ? implicitHeight : 0
        visible: page.view === "search"
        u: page.u
        label: qsTr("Search in the book")
        input.inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        onEntered: page.find()
        Keys.onDownPressed: page.focusRow(0)
    }
    Item {
        anchors {
            top: words.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "places"
            anchors.fill: parent
            model: page.rows
            currentIndex: -1
            delegate: ListRow {
                id: row

                required property var modelData
                required property int index

                objectName: "placeRow"
                width: list.width
                contentHeight: (page.view === "contents" ? 44 : 60) * page.u
                u: page.u
                lead: 16 + 18 * Math.min(4, modelData.depth)
                title: page.view === "search" ? "" : modelData.title
                detail: modelData.detail
                trailing: modelData.far
                strong: page.view === "contents" && index === page.here
                onClicked: page.open(modelData.at)

                Rectangle {
                    x: 6 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    width: 4 * page.u
                    height: parent.height - 20 * page.u
                    color: row.modelData.color || "transparent"
                    visible: page.view === "notes"
                }
                Text {
                    x: 16 * page.u
                    y: 8 * page.u
                    width: parent.width - 2 * x
                    visible: page.view === "search"
                    text: visible ? row.modelData.title : ""
                    textFormat: Text.StyledText
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    color: Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 16 * page.u
                }
            }
        }
        EmptyNote {
            u: page.u
            visible: list.count === 0 && !page.busy && (page.view !== "search" || page.hits !== null)
            title: page.view === "contents" ? qsTr("This book lists no contents") : page.view === "marks" ? qsTr("No bookmarks") : page.view === "notes" ? qsTr("Nothing highlighted") : qsTr("Not found")
            text: page.view === "marks" ? qsTr("Press M on a page to keep it here.") : page.view === "notes" ? qsTr("Hold a finger on a word, or press H, to choose words.") : ""
        }
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        // A comic has but its marks.
        actions: page.reader.notes === undefined ? [
            {
                id: "marks",
                icon: "bookmark",
                name: qsTr("Bookmarks"),
                on: true
            }
        ] : [
            {
                id: "contents",
                icon: "contents",
                name: qsTr("Contents"),
                on: page.view === "contents"
            },
            {
                id: "marks",
                icon: "bookmark",
                name: qsTr("Bookmarks"),
                on: page.view === "marks"
            },
            {
                id: "notes",
                icon: "tag",
                name: qsTr("Highlights"),
                on: page.view === "notes"
            },
            {
                id: "search",
                icon: "search",
                name: qsTr("Search"),
                on: page.view === "search"
            }
        ]
        onPicked: id => page.show(id)
    }
}
