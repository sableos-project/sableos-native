pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Shipwright.Reef 1.0
import "../components/Texts.js" as Texts
import "ui"

// Store: what is picked out, the categories, and what is installed. S
// searches, P, C and I show the three, U updates everything, R refreshes.
SablePage {
    id: page

    property string view: "picks"
    readonly property bool searching: searchBar.text.trim() !== ""
    // Headings, apps, categories and ways on, as one list.
    readonly property var rows: {
        void Reef.revision;
        return view === "picks" ? picks() : view === "categories" ? categories() : installed();
    }

    objectName: "storePage"

    function picks() {
        const out = [];
        const add = (heading, names, more) => {
            if (names.length === 0)
                return;
            out.push({
                heading: heading
            });
            names.slice(0, 4).forEach(n => out.push({
                    name: n
                }));
            if (more)
                out.push(more);
        };
        const names = model => {
            const all = [];
            for (let i = 0; i < model.count; i++)
                all.push(model.get(i).name);
            return all;
        };
        add(qsTr("Picked"), names(Reef.featuredModel));
        for (let i = 0; i < Reef.collectionsModel.count; i++) {
            const c = Reef.collectionsModel.get(i);
            add(c.title, c.apps, c.apps.length > 4 ? {
                kind: "collection",
                id: c.collectionId,
                title: c.title,
                label: qsTr("All of %1").arg(c.title)
            } : null);
        }
        if (Reef.collectionsModel.count === 0)
            add(qsTr("New and updated"), names(Reef.recentModel));
        return out;
    }

    function categories() {
        if (Reef.catalogueModel.count === 0 && Reef.categoriesModel.count === 0)
            return [];
        const out = [
            {
                kind: "all",
                id: "",
                title: qsTr("All apps"),
                label: qsTr("All apps")
            }
        ];
        for (let i = 0; i < Reef.categoriesModel.count; i++) {
            const c = Reef.categoriesModel.get(i);
            out.push({
                kind: "category",
                id: c.categoryId,
                title: c.label,
                label: c.label,
                count: c.count
            });
        }
        return out;
    }

    function installed() {
        const waiting = [];
        const current = [];
        for (let i = 0; i < Reef.installedModel.count; i++) {
            const app = Reef.installedModel.get(i);
            (app.installState === "update_available" ? waiting : current).push({
                name: app.name
            });
        }
        const out = [];
        if (waiting.length > 0)
            out.push({
                heading: qsTr("Updates")
            }, ...waiting);
        if (current.length > 0)
            out.push({
                heading: qsTr("Up to date")
            }, ...current);
        return out;
    }

    function show(name) {
        searchBar.clear();
        list.currentIndex = 0;
        view = name;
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

    function openApp(name) {
        pageStack.push(Qt.resolvedUrl("AppPage.qml"), {
            packageName: name
        });
    }

    function open(row) {
        if (row.name)
            openApp(row.name);
        else
            pageStack.push(Qt.resolvedUrl("BrowseList.qml"), {
                kind: row.kind,
                browseId: row.id,
                title: row.title
            });
    }

    function settings() {
        pageStack.push(Qt.resolvedUrl("StoreSettings.qml"));
    }

    function updateAll() {
        if (Reef.updatesCount === 0)
            Notices.show(qsTr("Every app is up to date"));
        else if (!Reef.jobsRunning)
            Reef.updateAll();
    }

    function refresh() {
        if (Reef.busy)
            return;
        Reef.refresh();
        Notices.show(qsTr("Looking for new apps"));
    }

    function mainMenu() {
        menu.show("", [
            {
                icon: "search",
                name: qsTr("Search"),
                key: "S",
                act: () => searchBar.start("")
            },
            Reef.updatesCount > 0 ? {
                icon: "download",
                name: qsTr("Update all"),
                key: "U",
                act: page.updateAll
            } : null,
            {
                icon: "refresh",
                name: qsTr("Refresh"),
                key: "R",
                act: page.refresh
            },
            {
                icon: "settings",
                name: qsTr("Settings"),
                key: "O",
                act: page.settings
            }
        ]);
    }

    keyed: event => {
        if (searching && results.keyed(event))
            return true;
        const on = list.currentItem && list.currentItem.item && list.currentItem.item.activeFocus;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(on ? list.currentIndex + 1 : 0, 1);
            return true;
        case Qt.Key_Up:
            toRow(list.currentIndex - 1, -1);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_S:
            searchBar.start("");
            return true;
        case Qt.Key_P:
            show("picks");
            return true;
        case Qt.Key_C:
            show("categories");
            return true;
        case Qt.Key_I:
            show("installed");
            return true;
        case Qt.Key_U:
            updateAll();
            return true;
        case Qt.Key_R:
            refresh();
            return true;
        case Qt.Key_O:
            settings();
            return true;
        case Qt.Key_T:
            toRow(0, 1);
            return true;
        case Qt.Key_B:
            toRow(rows.length - 1, -1);
            return true;
        case Qt.Key_Menu:
            mainMenu();
            return true;
        case Qt.Key_Escape:
        case Qt.Key_Back:
            if (!searching)
                return false;
            searchBar.clear();
            toRow(list.currentIndex, 1);
            return true;
        }
        return false;
    }

    // A refresh makes the rows anew: the selection stays where it was.
    onRowsChanged: if (status === PageStatus.Active && !searching && list.currentItem && !searchBar.shown && !menu.open)
        Qt.callLater(toRow, list.currentIndex, 1)
    onStatusChanged: if (status === PageStatus.Active) {
        if (searching)
            results.toRow(results.currentIndex);
        else
            toRow(list.currentIndex, 1);
    }
    Component.onDestruction: Reef.searchText = ""

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.view === "categories" ? qsTr("Categories") : page.view === "installed" ? qsTr("Installed") : qsTr("Store")
        note: Reef.busy ? Texts.busyText(Reef.busyText) : ""
        icon: "search"
        iconName: qsTr("Search")
        onIconClicked: searchBar.start("")
    }
    SearchBar {
        id: searchBar

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Search all apps")
        onTextChanged: Reef.searchText = text.trim()
        onEntered: page.searching ? results.toRow(0) : page.toRow(0, 1)
        onClosed: page.toRow(list.currentIndex, 1)
    }
    AppList {
        id: results

        objectName: "results"
        anchors {
            top: searchBar.bottom
            bottom: bar.top
        }
        width: parent.width
        u: page.u
        visible: page.searching
        model: page.searching ? Reef.catalogueModel : null
        onOpened: name => page.openApp(name)
    }
    ListView {
        id: list

        objectName: "storeList"
        anchors {
            top: searchBar.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        visible: !page.searching
        model: page.rows
        // The page moves in it, past the headings; a SilicaListView moves itself.
        keyNavigationEnabled: false
        highlightMoveDuration: 80

        delegate: Loader {
            id: slot

            required property var modelData
            required property int index

            width: list.width
            sourceComponent: modelData.heading !== undefined ? headingRow : modelData.name ? appRow : wayOn

            Component {
                id: headingRow

                ListHeading {
                    width: list.width
                    u: page.u
                    text: slot.modelData.heading
                }
            }
            Component {
                id: appRow

                AppRow {
                    width: list.width
                    u: page.u
                    name: slot.modelData.name
                    onClicked: page.open(slot.modelData)
                    onActiveFocusChanged: if (activeFocus)
                        list.currentIndex = slot.index
                }
            }
            Component {
                id: wayOn

                ListRow {
                    objectName: "way-" + (slot.modelData.id || slot.modelData.kind)
                    width: list.width
                    contentHeight: 46 * page.u
                    u: page.u
                    title: slot.modelData.label
                    trailing: slot.modelData.count || ""
                    tail: 44
                    onClicked: page.open(slot.modelData)
                    onActiveFocusChanged: if (activeFocus)
                        list.currentIndex = slot.index

                    SableIcon {
                        anchors.right: parent.right
                        anchors.rightMargin: 14 * page.u
                        y: (parent.height - height) / 2
                        size: 20 * page.u
                        name: "next"
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        readonly property string failed: Texts.message(page.view === "installed" ? Texts.withoutCatalogue(Reef.lastError) : Reef.lastError)

        u: page.u
        visible: page.searching ? results.count === 0 : page.rows.length === 0
        title: Reef.busy ? qsTr("Fetching the apps") : page.searching ? qsTr("No apps match") : failed !== "" ? qsTr("Couldn't load the apps") : page.view === "installed" ? qsTr("Nothing installed yet") : qsTr("No apps yet")
        text: Reef.busy ? "" : page.searching ? qsTr("Try another word, or fewer words.") : failed !== "" ? failed : page.view === "installed" ? qsTr("Apps you install from here are listed here.") : qsTr("Press R to look again.")
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "picks",
                icon: "favourite",
                name: qsTr("Picks"),
                on: page.view === "picks" && !page.searching
            },
            {
                id: "categories",
                icon: "grid",
                name: qsTr("Categories"),
                on: page.view === "categories" && !page.searching
            },
            {
                id: "installed",
                icon: "done",
                name: qsTr("Installed"),
                on: page.view === "installed" && !page.searching,
                count: Reef.updatesCount
            },
            {
                id: "search",
                icon: "search",
                name: qsTr("Search"),
                on: page.searching
            },
            {
                id: "more",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "search")
                searchBar.start("");
            else if (id === "more")
                page.mainMenu();
            else
                page.show(id);
        }
    }
}
