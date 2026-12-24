pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// The books: those being read, and all of them. Typing looks for one.
SablePage {
    id: page

    property var app
    property string view: ""
    readonly property bool reading: app.books.some(b => b.opened > 0 && b.progress < 0.995)
    // Until chosen: what is being read, if anything is.
    readonly property string shown: view !== "" ? view : reading ? "reading" : "all"
    readonly property var books: Reading.shelf(app.books, shown, search.text, app.sortStore.value)

    objectName: "shelfPage"
    onStatusChanged: if (status === PageStatus.Active)
        app.refresh()

    function show(id) {
        view = id;
        list.currentIndex = -1;
        page.forceActiveFocus();
    }

    function open(book) {
        if (book.fault) {
            menu.show(qsTr("This file cannot be read"), [
                {
                    icon: "close",
                    name: qsTr("Close"),
                    act: () => {}
                }
            ]);
            return;
        }
        app.openBook(book.path);
    }

    // What can be done with one book.
    function bookItems(book) {
        const done = Reading.finished(book);
        const read = on => () => app.service.ask("SetRead", ["s", "b"], [book.path, on], () => app.refresh());
        return [
            {
                icon: "open-book",
                name: qsTr("Read"),
                act: () => open(book)
            },
            {
                icon: "document",
                name: qsTr("About this book"),
                act: () => pageStack.push(Qt.resolvedUrl("AboutPage.qml"), {
                        app: app,
                        book: book
                    })
            },
            done ? null : {
                icon: "check",
                name: qsTr("Mark as finished"),
                act: read(true)
            }, done || book.opened > 0 ? {
                icon: "undo",
                name: qsTr("Mark as not begun"),
                act: read(false)
            } : null,
            {
                icon: "delete",
                name: qsTr("Delete it"),
                act: () => sure(book)
            }
        ];
    }

    function sure(book) {
        menu.show(qsTr("Delete %1 from the phone?").arg(book.title), [
            {
                icon: "close",
                name: qsTr("No, keep it"),
                act: () => {}
            },
            {
                icon: "delete",
                name: qsTr("Delete the file"),
                act: () => app.service.ask("Delete", "s", [book.path], () => app.refresh(), (name, words) => menu.show(String(words || name), [
                            {
                                icon: "close",
                                name: qsTr("Close"),
                                act: () => {}
                            }
                        ]))
            }
        ]);
    }

    function openSorts() {
        menu.show(qsTr("All books by"), Reading.sorts.map(id => ({
                    icon: app.sortStore.value === id ? "check" : "sort",
                    name: Reading.sortNames[id],
                    act: () => {
                        app.sortStore.value = id;
                        show("all");
                    }
                })));
    }

    function openPage(name) {
        pageStack.push(Qt.resolvedUrl(name), {
            app: app
        });
    }

    function pick(id) {
        switch (id) {
        case "catalogs":
            return openPage("CatalogPage.qml");
        case "add":
            return menu.show(qsTr("Add from another folder"), [
                {
                    icon: "open-book",
                    name: qsTr("Books and comics"),
                    act: () => pick("addBooks")
                },
                {
                    icon: "headphones",
                    name: qsTr("Audiobooks"),
                    act: () => pick("addAudio")
                }
            ]);
        case "notes":
            return openPage("NotesPage.qml");
        case "addAudio":
            return pageStack.push(Qt.resolvedUrl("sable/ui/FolderPicker.qml"), {
                service: app.audiobooks,
                heading: qsTr("Add audiobooks"),
                about: qsTr("Choose a book's folder, or a folder of books. They play in Media: press Listen. The files stay where they are, and copies are shown once."),
                none: qsTr("No sound files are in this folder."),
                icon: "headphones"
            });
        case "addBooks":
            return pageStack.push(Qt.resolvedUrl("sable/ui/FolderPicker.qml"), {
                service: app.service,
                heading: qsTr("Add books"),
                about: qsTr("Choose a folder, or one file, to have its books and comics in Reader. The files stay where they are, and copies are shown once."),
                none: qsTr("No EPUB, PDF, CBZ, CBR or TXT files are in this folder."),
                icon: "open-book"
            });
        case "listen":
            return app.listen();
        }
        show(id);
    }

    function openMenu() {
        const on = list.activeFocus && list.currentIndex >= 0 ? books[list.currentIndex] : null;
        menu.show(on ? on.title : qsTr("Reader"), (on ? bookItems(on) : []).concat([
            {
                icon: "world",
                name: qsTr("Get books from a catalog"),
                act: () => pick("catalogs")
            },
            {
                icon: "add",
                name: qsTr("Add from another folder"),
                act: () => pick("add")
            },
            {
                icon: "headphones",
                name: qsTr("Audiobooks, in Media"),
                act: () => pick("listen")
            },
            {
                icon: "dictionary",
                name: qsTr("Dictionary"),
                act: () => openPage("LookupPage.qml")
            },
            {
                icon: "tag",
                name: qsTr("Highlights in all books"),
                act: () => pick("notes")
            },
            {
                icon: "sort",
                name: qsTr("Sort: %1").arg(Reading.sortNames[app.sortStore.value] || Reading.sortNames.title),
                act: openSorts
            },
            {
                icon: "check",
                name: qsTr("Finished books"),
                act: () => show("finished")
            },
            {
                icon: "text-size",
                name: qsTr("How books look"),
                act: () => openPage("LooksPage.qml")
            }
        ]));
    }

    function focusList() {
        if (list.count === 0)
            return false;
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
        return true;
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            show(shown === "all" ? "reading" : "all");
            return true;
        case Qt.Key_Menu:
            openMenu();
            return true;
        case Qt.Key_Down:
            return !list.activeFocus && focusList();
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (!list.activeFocus && list.count > 0)
                open(books[0]);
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
        title: search.text !== "" ? qsTr("Books") : page.shown === "all" ? qsTr("All books") : page.shown === "finished" ? qsTr("Finished") : qsTr("Reading")
        icon: "menu"
        iconName: qsTr("Menu")
        onIconClicked: page.openMenu()
        note: page.app.problem !== "" ? page.app.problem : page.books.length > 0 ? page.books.length : ""
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Title or author")
        onTextChanged: list.currentIndex = -1
        onEntered: page.focusList()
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

            objectName: "books"
            anchors.fill: parent
            model: page.books
            currentIndex: -1
            delegate: ListRow {
                id: row

                required property var modelData
                required property int index

                objectName: "bookRow"
                width: list.width
                contentHeight: 84 * page.u
                u: page.u
                lead: 72
                title: modelData.title
                detail: modelData.author
                trailing: Reading.begun(modelData)
                trailingColor: modelData.fault ? Look.alert : Look.accent
                onClicked: page.open(modelData)
                onMenuRequested: page.menu.show(modelData.title, page.bookItems(modelData))

                BookCover {
                    x: 12 * page.u
                    y: 6 * page.u
                    width: 48 * page.u
                    height: row.contentHeight - 2 * y
                    u: page.u
                    book: row.modelData
                }
                Rectangle {
                    objectName: "progress"
                    x: row.lead * page.u
                    y: row.contentHeight - 8 * page.u
                    width: (row.width - x - 16 * page.u) * row.modelData.progress
                    height: 2 * page.u
                    color: Look.accent
                    visible: row.modelData.opened > 0
                }
            }
        }
        EmptyNote {
            u: page.u
            visible: page.app.loaded && list.count === 0
            title: search.text !== "" ? qsTr("No book like that") : page.shown === "all" ? qsTr("No books yet") : page.shown === "finished" ? qsTr("Nothing finished yet") : qsTr("Nothing begun")
            text: search.text !== "" ? "" : page.shown === "all" ? qsTr("Put EPUB, PDF, CBZ, CBR or TXT files in Documents, Downloads or a folder called Books, on the phone or its memory card, or press Add for another folder, or audiobooks, or Get books for free ones.") : qsTr("The book you are in shows here.")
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
                id: "reading",
                icon: "open-book",
                name: qsTr("Reading"),
                on: page.shown === "reading"
            },
            {
                id: "all",
                icon: "books",
                name: qsTr("All books"),
                on: page.shown === "all"
            },
            {
                id: "add",
                icon: "add",
                name: qsTr("Add")
            },
            {
                id: "catalogs",
                icon: "world",
                name: qsTr("Get books")
            },
            {
                id: "listen",
                icon: "headphones",
                name: qsTr("Listen")
            }
        ]
        onPicked: id => page.pick(id)
    }
}
