pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../NotesStore.js" as Store
import "Lines.js" as Lines
import "ui"
import "ui/Look.js" as Look

// The notes: all of them, those without tasks, the tasks in them or the
// folders. N or C is a new note, S searches, Left and Right change the list,
// P pins, D deletes, T and B go to the top and the bottom.
SablePage {
    id: page

    property var store
    readonly property var sorting: store.sortSetting
    property string view: "all"
    property string folder: "" // the open one's tag
    property bool inFolder: false
    readonly property string order: sorting.value
    readonly property var views: ["all", "notes", "tasks", "folders"]
    readonly property bool showsNotes: view === "all" || view === "notes" || inFolder
    readonly property var rows: {
        const all = store.notes;
        if (view === "folders" && !inFolder)
            return Store.folders(all).filter(f => searchBar.text === "" || folderName(f.tag).toLowerCase().includes(searchBar.text.trim().toLowerCase()));
        if (view === "tasks" && !inFolder) {
            const wanted = searchBar.text.trim().toLowerCase();
            const found = Store.tasks(sorted(all)).filter(t => t.text.toLowerCase().includes(wanted));
            // The open ones first; sort() here does not keep equals in order.
            return found.filter(t => !t.checked).concat(found.filter(t => t.checked));
        }
        let list = inFolder ? Store.inFolder(all, folder) : all;
        if (view === "notes" && !inFolder)
            list = list.filter(n => Lines.left(n.content) === "");
        return sorted(Store.search(list, searchBar.text));
    }

    objectName: "notesHome"

    function sorted(notes) {
        if (order !== "title")
            return Store.sorted(notes);
        return notes.slice().sort((a, b) => (b.pinned === true) - (a.pinned === true) || titleOf(a).localeCompare(titleOf(b)));
    }

    function titleOf(note) {
        return Lines.plainTitle(Lines.shown(Store.titleOf(Store.text(note)))) || qsTr("Untitled");
    }

    function folderName(tag) {
        return tag === "" ? qsTr("No folder") : tag;
    }

    function show(name) {
        inFolder = false;
        view = name;
        searchBar.clear();
        toList(0);
    }

    function openFolder(tag) {
        folder = tag;
        inFolder = true;
        searchBar.clear();
        toList(0);
    }

    function open(id) {
        store.openNote(id);
    }

    function newNote() {
        store.newNote(inFolder ? folder : "");
    }

    function toList(index) {
        list.forceLayout();
        list.currentIndex = Math.max(0, Math.min(index, list.count - 1));
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
        else
            list.forceActiveFocus();
    }

    function toggle(task) {
        const at = list.currentIndex;
        store.save(Store.toggleTask(store.notes, task.noteId, task.line, Date.now()));
        toList(at);
    }

    function pin(note) {
        store.save(Store.setPinned(store.notes, note.id, !note.pinned));
    }

    function remove(note) {
        const at = list.currentIndex;
        remorse.execute(qsTr("Deleting note"), () => {
            page.store.save(Store.remove(page.store.notes, note.id));
            page.toList(at);
        });
    }

    function sortMenu() {
        const to = (id, name) => ({
                    icon: order === id ? "check" : "",
                    name: name,
                    act: () => sorting.value = id
                });
        menu.show(qsTr("Sort by"), [to("date", qsTr("Last changed")), to("title", qsTr("Title"))]);
    }

    function rowMenu(row) {
        if (!showsNotes) {
            if (view === "tasks")
                menu.show(row.text, [
                    {
                        icon: row.checked ? "unticked" : "ticked",
                        name: row.checked ? qsTr("Not done") : qsTr("Done"),
                        act: () => page.toggle(row)
                    },
                    {
                        icon: "note",
                        name: qsTr("Open its note"),
                        key: "O",
                        act: () => page.open(row.noteId)
                    }
                ]);
            else
                menu.show(folderName(row.tag), [
                    {
                        icon: "folder",
                        name: qsTr("Open"),
                        act: () => page.openFolder(row.tag)
                    }
                ]);
            return;
        }
        menu.show(titleOf(row), [
            {
                icon: "note",
                name: qsTr("Open"),
                act: () => page.open(row.id)
            },
            {
                icon: row.pinned ? "unpin" : "pin",
                name: row.pinned ? qsTr("Unpin") : qsTr("Pin to the top"),
                key: "P",
                act: () => page.pin(row)
            },
            {
                icon: "folder",
                name: qsTr("Move to a folder"),
                key: "F",
                act: () => page.store.moveNote(row.id, menu)
            },
            {
                icon: "delete",
                name: qsTr("Delete"),
                key: "D",
                act: () => page.remove(row)
            }
        ]);
    }

    function mainMenu() {
        menu.show("", [
            {
                icon: "add",
                name: qsTr("New note"),
                key: "N",
                act: page.newNote
            },
            {
                icon: "checklist",
                name: qsTr("New task list"),
                key: "L",
                act: () => page.store.newNote(page.inFolder ? page.folder : "", Lines.EMPTY + " ")
            },
            {
                icon: "search",
                name: qsTr("Search"),
                key: "S",
                act: () => searchBar.start("")
            },
            {
                icon: "sort",
                name: qsTr("Sort"),
                act: page.sortMenu
            }
        ]);
    }

    keyed: event => {
        const row = list.currentItem && list.currentItem.activeFocus ? rows[list.currentIndex] : null;
        if (searchBar.shown && event.key === Qt.Key_Down) {
            toList(0);
            return true;
        }
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            {
                const n = views.length;
                show(views[(views.indexOf(view) + (event.key === Qt.Key_Left ? n - 1 : 1)) % n]);
                return true;
            }
        case Qt.Key_Down:
            toList(row ? list.currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            toList(list.currentIndex - 1);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_Menu:
            if (row)
                rowMenu(row);
            else
                mainMenu();
            return true;
        case Qt.Key_N:
        case Qt.Key_C:
            newNote();
            return true;
        case Qt.Key_L:
            store.newNote(inFolder ? folder : "", Lines.EMPTY + " ");
            return true;
        case Qt.Key_S:
            searchBar.start("");
            return true;
        case Qt.Key_T:
            toList(0);
            return true;
        case Qt.Key_B:
            toList(list.count - 1);
            return true;
        case Qt.Key_Space:
            if (!row || showsNotes || view !== "tasks")
                return false;
            toggle(row);
            return true;
        case Qt.Key_O:
            if (!row || showsNotes || view !== "tasks")
                return false;
            open(row.noteId);
            return true;
        }
        if (!row || !showsNotes)
            return false;
        switch (event.key) {
        case Qt.Key_P:
            pin(row);
            return true;
        case Qt.Key_F:
            store.moveNote(row.id, menu);
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            remove(row);
            return true;
        }
        return false;
    }

    onStatusChanged: if (status === PageStatus.Active)
        toList(list.currentIndex)
    // Back out of an open folder is to the folders.
    backNavigation: !inFolder
    Keys.onPressed: event => {
        if (inFolder && (event.key === Qt.Key_Back || event.key === Qt.Key_Escape)) {
            event.accepted = true;
            show("folders");
        }
    }

    RemorsePopup {
        id: remorse
    }
    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.inFolder ? page.folderName(page.folder) : qsTr("Notes")
        icon: "search"
        iconName: qsTr("Search")
        icon2: page.inFolder ? "close" : ""
        icon2Name: qsTr("Close folder")
        onIconClicked: searchBar.start("")
        onIcon2Clicked: page.show("folders")
    }
    TabRow {
        id: tabs

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        current: page.view
        names: [
            {
                id: "all",
                name: qsTr("All")
            },
            {
                id: "notes",
                name: qsTr("Notes")
            },
            {
                id: "tasks",
                name: qsTr("Tasks")
            },
            {
                id: "folders",
                name: qsTr("Folders")
            }
        ]
        onPicked: id => page.show(id)
    }
    SearchBar {
        id: searchBar

        anchors.top: tabs.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Search notes")
        onEntered: page.toList(0)
        onClosed: {
            clear();
            page.toList(0);
        }
    }
    SilicaListView {
        id: list

        objectName: "notesList"
        anchors {
            top: searchBar.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        model: page.rows
        highlightMoveDuration: 80

        delegate: ListRow {
            id: item

            required property var modelData
            required property int index
            readonly property bool isTask: modelData.noteId !== undefined
            readonly property bool isFolder: modelData.count !== undefined
            readonly property string tasksLeft: isTask || isFolder ? "" : Lines.left(modelData.content)

            objectName: "row"
            width: list.width
            u: page.u
            lead: 52
            title: isTask ? modelData.text : isFolder ? page.folderName(modelData.tag) : page.titleOf(modelData)
            detail: isTask ? page.titleOf(page.store.notes.find(n => n.id === modelData.noteId)) : isFolder ? "" : tasksLeft || Lines.preview(Lines.shown(Store.text(modelData)))
            trailing: isTask ? "" : isFolder ? modelData.count : Store.when(modelData.timestamp, new Date())
            opacity: isTask && modelData.checked ? 0.6 : 1
            onClicked: {
                list.currentIndex = index;
                if (isTask)
                    page.toggle(modelData);
                else if (isFolder)
                    page.openFolder(modelData.tag);
                else
                    page.open(modelData.id);
            }
            onMenuRequested: {
                forceActiveFocus();
                page.rowMenu(modelData);
            }
            onActiveFocusChanged: if (activeFocus)
                list.currentIndex = index

            SableIcon {
                x: 16 * page.u
                y: (item.contentHeight - height) / 2
                size: 24 * page.u
                name: item.isTask ? (item.modelData.checked ? "ticked" : "unticked") : item.isFolder ? "folder" : item.modelData.pinned ? "pin" : item.tasksLeft !== "" ? "checklist" : "note"
                color: item.isTask && !item.modelData.checked || item.modelData.pinned ? Look.accent : Look.ink
            }
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: searchBar.text !== "" ? qsTr("Nothing found") : page.view === "tasks" && !page.inFolder ? qsTr("No tasks") : qsTr("No notes")
        text: searchBar.text !== "" ? qsTr("Try another word.") : page.view === "tasks" && !page.inFolder ? qsTr("Press L for a new task list.") : qsTr("Press N to write one.")
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "sort",
                icon: "sort",
                name: qsTr("Sort")
            },
            {
                id: "list",
                icon: "checklist",
                name: qsTr("Task list")
            },
            {
                id: "new",
                icon: "add",
                name: qsTr("New note"),
                main: true
            },
            {
                id: "folders",
                icon: "folder",
                name: qsTr("Folders"),
                on: page.view === "folders"
            },
            {
                id: "more",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            switch (id) {
            case "sort":
                return page.sortMenu();
            case "list":
                return page.store.newNote(page.inFolder ? page.folder : "", Lines.EMPTY + " ");
            case "new":
                return page.newNote();
            case "folders":
                return page.show("folders");
            default:
                page.mainMenu();
            }
        }
    }
}
