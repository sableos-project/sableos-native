pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Files 1.0
import "Kinds.js" as Kinds
import "ui"

// A folder. Space picks files; F shares, C copies, X moves and D deletes the
// picked ones or the one in focus, V puts here what was copied, N makes a
// folder, S searches from here down, O changes the order.
SablePage {
    id: page

    property var shelf
    property alias folder: files.folder
    property string title: folder.substring(folder.lastIndexOf("/") + 1)
    readonly property alias entries: files
    property var picked: [] // paths
    property var found: []
    readonly property bool searching: searchBar.text.trim() !== ""
    readonly property bool canPaste: shelf.paths.length > 0 && !shelf.transfer.busy

    objectName: "folderPage"

    function toRow(index) {
        list.forceLayout();
        list.currentIndex = Math.max(0, Math.min(index, list.count - 1));
        (list.currentItem || page).forceActiveFocus();
    }

    // The picked files, or the one in focus.
    function chosen() {
        if (picked.length > 0) {
            const out = [];
            for (let i = 0; i < files.count; i++) {
                const e = files.get(i);
                if (picked.indexOf(e.path) >= 0)
                    out.push(e);
            }
            return out;
        }
        return list.currentItem && list.currentItem.activeFocus ? [list.currentItem.entry] : [];
    }

    function pick(entry) {
        picked = picked.indexOf(entry.path) >= 0 ? picked.filter(p => p !== entry.path) : picked.concat([entry.path]);
    }

    function paste() {
        if (canPaste)
            actions.report(shelf.paste(folder));
        else
            Notices.show(qsTr("Nothing is copied. Press C on a file first."));
    }

    function newFolder() {
        pageStack.push(Qt.resolvedUrl("NameForm.qml"), {
            title: qsTr("New folder")
        }).named.connect(name => actions.report(files.createFolder(name)));
    }

    function sortMenu() {
        const to = (id, name) => ({
                    icon: files.sort === id ? "check" : "",
                    name: name,
                    act: () => files.sort = id
                });
        menu.show(qsTr("Sort by"), [to("name", qsTr("Name")), to("modified", qsTr("Newest first")), to("size", qsTr("Largest first"))]);
    }

    function mainMenu() {
        menu.show(title, [canPaste ? {
                icon: "paste",
                name: shelf.moving ? qsTr("Move here") : qsTr("Copy here"),
                key: "V",
                act: page.paste
            } : null,
            {
                icon: "new-folder",
                name: qsTr("New folder"),
                key: "N",
                act: page.newFolder
            },
            {
                icon: "sort",
                name: qsTr("Sort"),
                key: "O",
                act: page.sortMenu
            },
            {
                icon: "search",
                name: qsTr("Search"),
                key: "S",
                act: () => searchBar.start("")
            },
            {
                icon: "ticked",
                name: qsTr("Pick all"),
                act: () => {
                    const all = [];
                    for (let i = 0; i < files.count; i++)
                        all.push(files.get(i).path);
                    page.picked = all;
                }
            }
        ]);
    }

    keyed: event => {
        const row = list.currentItem && list.currentItem.activeFocus ? list.currentItem.entry : null;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(row ? list.currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            toRow(list.currentIndex - 1);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        const on = chosen();
        if (on.length > 0 && actions.keyed(event, on))
            return true;
        switch (event.key) {
        case Qt.Key_V:
            paste();
            return true;
        case Qt.Key_N:
            newFolder();
            return true;
        case Qt.Key_O:
            sortMenu();
            return true;
        case Qt.Key_S:
            searchBar.start("");
            return true;
        case Qt.Key_T:
            toRow(0);
            return true;
        case Qt.Key_B:
            toRow(list.count - 1);
            return true;
        case Qt.Key_Escape:
            if (picked.length === 0)
                return false;
            picked = [];
            return true;
        case Qt.Key_Menu:
            mainMenu();
            return true;
        }
        return false;
    }

    onStatusChanged: if (status === PageStatus.Active)
        toRow(list.currentIndex)

    FolderModel {
        id: files

        sort: "name"
    }
    FileActions {
        id: actions

        page: page
        shelf: page.shelf
        files: files
        onChanged: {
            page.picked = [];
            if (page.searching)
                page.found = files.find(page.folder, searchBar.text);
            if (page.status === PageStatus.Active)
                page.toRow(list.currentIndex);
        }
    }
    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.picked.length > 0 ? qsTr("%1 picked").arg(page.picked.length) : page.title
        note: page.picked.length > 0 ? "" : Kinds.countText(files.count)
        icon: page.picked.length > 0 ? "close" : "search"
        iconName: page.picked.length > 0 ? qsTr("Pick none") : qsTr("Search")
        onIconClicked: {
            if (page.picked.length > 0)
                page.picked = [];
            else
                searchBar.start("");
        }
    }
    SearchBar {
        id: searchBar

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Search in %1").arg(page.title)
        onTextChanged: page.found = page.searching ? files.find(page.folder, text) : []
        onEntered: page.toRow(0)
        onClosed: page.toRow(0)
    }
    SilicaListView {
        id: list

        objectName: "folderView"
        anchors {
            top: searchBar.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        model: page.searching ? page.found : files
        highlightMoveDuration: 80

        delegate: FileRow {
            id: row

            required property var model
            required property int index

            objectName: "entry-" + (entry?.name ?? "")
            width: list.width
            contentHeight: 50 * page.u
            u: page.u
            of: model.modelData || ({
                    name: model.name,
                    path: model.path,
                    url: model.url,
                    isDir: model.isDir,
                    size: model.size,
                    modified: model.modified,
                    mimeType: model.mimeType
                })
            where: page.searching ? Kinds.folderOf(entry?.path ?? "") : ""
            picked: page.picked.indexOf(entry?.path) >= 0
            Keys.onSpacePressed: page.pick(entry)
            onClicked: {
                if (page.picked.length > 0)
                    page.pick(entry);
                else
                    actions.open(entry);
            }
            onMenuRequested: {
                forceActiveFocus();
                actions.menuFor(page.picked.length > 0 ? page.chosen() : [entry]);
            }
            onActiveFocusChanged: if (activeFocus)
                list.currentIndex = index
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: page.searching ? qsTr("Nothing found") : qsTr("No files")
        text: page.searching ? qsTr("Try a part of the file's name.") : qsTr("Press N for a new folder.")
    }
    Transfer {
        u: page.u
        shelf: page.shelf
        anchors.bottom: bar.top
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: page.picked.length > 0 ? [
            {
                id: "share",
                icon: "share",
                name: qsTr("Share")
            },
            {
                id: "copy",
                icon: "copy",
                name: qsTr("Copy")
            },
            {
                id: "move",
                icon: "cut",
                name: qsTr("Move")
            },
            {
                id: "delete",
                icon: "delete",
                name: qsTr("Delete")
            },
            {
                id: "none",
                icon: "close",
                name: qsTr("Done")
            }
        ] : [
            {
                id: "sort",
                icon: "sort",
                name: qsTr("Sort")
            },
            {
                id: "paste",
                icon: "paste",
                name: page.shelf.moving ? qsTr("Move here") : qsTr("Paste"),
                off: !page.canPaste,
                count: page.shelf.paths.length
            },
            {
                id: "new",
                icon: "new-folder",
                name: qsTr("New folder"),
                main: true
            },
            {
                id: "search",
                icon: "search",
                name: qsTr("Search")
            },
            {
                id: "more",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            const on = page.chosen();
            switch (id) {
            case "share":
                return actions.send(on);
            case "copy":
            case "move":
                actions.put(on, id === "move");
                page.picked = [];
                return;
            case "delete":
                return actions.remove(on);
            case "none":
                page.picked = [];
                return;
            case "sort":
                return page.sortMenu();
            case "paste":
                return page.paste();
            case "new":
                return page.newFolder();
            case "search":
                return searchBar.start("");
            default:
                page.mainMenu();
            }
        }
    }
}
