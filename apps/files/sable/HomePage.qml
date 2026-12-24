pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Files 1.0
import "Kinds.js" as Kinds
import "ui"
import "ui/Look.js" as Look

// Files: the places they are in, then the newest ones. P shows the places, E
// the newest alone, S searches in all of them.
SablePage {
    id: page

    property var shelf
    property string view: "places"
    property var places: []
    property var recent: []
    property var found: []
    readonly property bool searching: searchBar.text.trim() !== ""
    // Headings, places and files as one list.
    readonly property var rows: searching ? found.map(e => ({
                entry: e,
                where: Kinds.folderOf(e.path)
            })) : (view === "places" ? [
            {
                heading: qsTr("Places")
            }
        ].concat(places.map(p => ({
                    place: p
                })), recent.length > 0 ? [
            {
                heading: qsTr("Recent")
            }
        ] : [], recent.slice(0, 5).map(e => ({
                    entry: e
                }))) : recent.map(e => ({
                    entry: e
                })))

    objectName: "filesPage"
    steps: true

    function load() {
        places = files.places();
        recent = files.find("", "");
        if (searching)
            found = files.find("", searchBar.text);
    }

    function show(name) {
        view = name;
        searchBar.clear();
        toRow(0, 1);
    }

    // To the row at `index`, past a heading in the way of `by`.
    function toRow(index, by) {
        list.forceLayout();
        let i = Math.max(0, Math.min(index, rows.length - 1));
        while (rows[i] && rows[i].heading !== undefined)
            i += i === 0 ? 1 : by;
        if (!rows[i])
            return page.forceActiveFocus();
        list.currentIndex = i;
        list.positionViewAtIndex(rows[i - 1] && rows[i - 1].heading !== undefined ? i - 1 : i, ListView.Contain);
        list.currentItem.item.forceActiveFocus();
    }

    function open(row) {
        if (row.place)
            pageStack.push(Qt.resolvedUrl("FolderPage.qml"), {
                folder: row.place.path,
                title: Kinds.placeName(row.place),
                shelf: shelf
            });
        else
            actions.open(row.entry);
    }

    function rowMenu(row) {
        if (row.entry)
            return actions.menuFor([row.entry]);
        menu.show(Kinds.placeName(row.place), [
            {
                icon: "folder",
                name: qsTr("Open"),
                act: () => page.open(row)
            },
            row.place.removable ? {
                icon: "usb",
                name: qsTr("Eject"),
                act: () => files.eject(row.place.path)
            } : null]);
    }

    function newFolder() {
        const home = places.find(p => p.id === "documents") || places[0];
        if (!home)
            return;
        pageStack.push(Qt.resolvedUrl("NameForm.qml"), {
            title: qsTr("New folder in %1").arg(Kinds.placeName(home))
        }).named.connect(name => {
            files.folder = home.path;
            actions.report(files.createFolder(name));
        });
    }

    function mainMenu() {
        menu.show("", [
            {
                icon: "search",
                name: qsTr("Search"),
                key: "S",
                act: () => searchBar.start("")
            },
            {
                icon: "new-folder",
                name: qsTr("New folder"),
                key: "N",
                act: page.newFolder
            },
            view !== "places" ? {
                icon: "home",
                name: qsTr("Places"),
                key: "P",
                act: () => page.show("places")
            } : null, view !== "recent" ? {
                icon: "history",
                name: qsTr("Recent"),
                key: "E",
                act: () => page.show("recent")
            } : null]);
    }

    keyed: event => {
        const on = list.currentItem && list.currentItem.item && list.currentItem.item.activeFocus;
        const row = on ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(row ? list.currentIndex + 1 : 0, 1);
            return true;
        case Qt.Key_Up:
            toRow(list.currentIndex - 1, -1);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        if (row && row.entry && actions.keyed(event, [row.entry]))
            return true;
        switch (event.key) {
        case Qt.Key_S:
            searchBar.start("");
            return true;
        case Qt.Key_N:
            newFolder();
            return true;
        case Qt.Key_P:
            show("places");
            return true;
        case Qt.Key_E:
            show("recent");
            return true;
        case Qt.Key_T:
            toRow(0, 1);
            return true;
        case Qt.Key_B:
            toRow(rows.length - 1, -1);
            return true;
        case Qt.Key_Menu:
            if (row)
                rowMenu(row);
            else
                mainMenu();
            return true;
        }
        return false;
    }

    onStatusChanged: if (status === PageStatus.Activating)
        load()
    else if (status === PageStatus.Active)
        toRow(list.currentIndex, 1)
    Component.onCompleted: load()

    FolderModel {
        id: files

        onEjected: (path, error) => {
            page.load();
            Notices.show(error === "" ? qsTr("Safe to remove") : error);
        }
    }
    FileActions {
        id: actions

        page: page
        shelf: page.shelf
        files: files
        onChanged: {
            const at = list.currentIndex;
            page.load();
            if (page.status === PageStatus.Active)
                page.toRow(at, 1);
        }
    }
    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.view === "recent" ? qsTr("Recent") : qsTr("Files")
        icon: "search"
        iconName: qsTr("Search")
        onIconClicked: searchBar.start("")
    }
    SearchBar {
        id: searchBar

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Search all files")
        onTextChanged: page.found = page.searching ? files.find("", text) : []
        onEntered: page.toRow(0, 1)
        onClosed: page.toRow(0, 1)
    }
    ListView {
        id: list

        objectName: "filesList"
        anchors {
            top: searchBar.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        model: page.rows
        // The page moves in it, past the headings; a SilicaListView moves itself.
        keyNavigationEnabled: false
        highlightMoveDuration: 80

        delegate: Loader {
            id: slot

            required property var modelData
            required property int index

            width: list.width
            sourceComponent: modelData.heading !== undefined ? headingRow : modelData.place ? placeRow : fileRow

            Component {
                id: headingRow

                ListHeading {
                    width: list.width
                    u: page.u
                    text: slot.modelData.heading
                }
            }
            Component {
                id: placeRow

                ListRow {
                    objectName: "place-" + slot.modelData.place.id
                    width: list.width
                    contentHeight: 50 * page.u
                    u: page.u
                    lead: 52
                    title: Kinds.placeName(slot.modelData.place)
                    detail: slot.modelData.place.removable ? qsTr("Memory card or USB drive") : Kinds.countText(slot.modelData.place.count || 0)
                    onClicked: page.open(slot.modelData)
                    onMenuRequested: page.rowMenu(slot.modelData)
                    onActiveFocusChanged: if (activeFocus)
                        list.currentIndex = slot.index

                    SableIcon {
                        x: 16 * page.u
                        y: (parent.height - height) / 2
                        size: 24 * page.u
                        name: Kinds.placeIcon(slot.modelData.place)
                    }
                }
            }
            Component {
                id: fileRow

                FileRow {
                    objectName: "file-" + entry.name
                    width: list.width
                    contentHeight: 50 * page.u
                    u: page.u
                    of: slot.modelData.entry
                    where: slot.modelData.where || ""
                    onClicked: page.open(slot.modelData)
                    onMenuRequested: page.rowMenu(slot.modelData)
                    onActiveFocusChanged: if (activeFocus)
                        list.currentIndex = slot.index
                }
            }
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: page.rows.length === 0
        title: page.searching ? qsTr("Nothing found") : qsTr("No files yet")
        text: page.searching ? qsTr("Try a part of the file's name.") : ""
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
        actions: [
            {
                id: "places",
                icon: "home",
                name: qsTr("Places"),
                on: page.view === "places"
            },
            {
                id: "recent",
                icon: "history",
                name: qsTr("Recent"),
                on: page.view === "recent"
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
            if (id === "new")
                page.newFolder();
            else if (id === "search")
                searchBar.start("");
            else if (id === "more")
                page.mainMenu();
            else
                page.show(id);
        }
    }
}
