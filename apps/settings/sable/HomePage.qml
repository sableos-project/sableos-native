pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "ui"
import "ui/Look.js" as Look
import "Places.js" as Places

// Settings: what is used most first, then the rest in three groups. Typing
// searches, in everyday words, and Enter opens the first found.
SablePage {
    id: page

    property var app
    readonly property bool searching: search.text.trim() !== ""

    function open(entry) {
        if (entry.app)
            Navigation.launchApp(entry.app);
        else
            page.app.openPage(entry.page);
    }

    function row(entry, section) {
        const id = Places.idOf(entry);
        return {
            id: id,
            section: section,
            icon: Places.icons[id] || "settings",
            title: Places.name(entry),
            detail: overview.summary(id) || Places.about[id] || "",
            act: () => page.open(entry)
        };
    }

    function setDoNotDisturb(on) {
        Settings.dndEnabled = on;
        Audio.setDoNotDisturb(on);
    }

    function showMore() {
        menu.show(qsTr("Settings"), [
            {
                icon: "airplane",
                name: Network.airplaneModeEnabled ? qsTr("Stop airplane mode") : qsTr("Airplane mode"),
                act: () => Network.setAirplaneMode(!Network.airplaneModeEnabled)
            },
            {
                icon: "quiet",
                name: Settings.dndEnabled ? qsTr("Stop Do not disturb") : qsTr("Do not disturb"),
                act: () => page.setDoNotDisturb(!Settings.dndEnabled)
            },
            {
                icon: "info",
                name: qsTr("About this phone"),
                act: () => page.app.openPage("about")
            }
        ]);
    }

    onStatusChanged: if (status === PageStatus.Active && !search.shown && !menu.open)
        list.focusRow(list.currentIndex)
    // The rows found start from the first.
    onSearchingChanged: list.currentIndex = 0

    keyed: event => {
        if (event.key === Qt.Key_Menu) {
            showMore();
            return true;
        }
        if ((event.key === Qt.Key_Escape || event.key === Qt.Key_Back) && searching) {
            search.clear();
            list.focusRow(0);
            return true;
        }
        if (!event.isAutoRepeat && !(event.modifiers & Qt.ControlModifier) && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    Overview {
        id: overview
    }
    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("Settings")
        height: search.shown ? 0 : 46 * u
        visible: !search.shown
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Search settings")
        onEntered: {
            if (page.searching && list.count > 0)
                list.press(list.shown[0], 0);
        }
        onClosed: list.focusRow(0)
        // Down goes into what is found, and Enter opens the first.
        Keys.priority: Keys.BeforeItem
        Keys.onDownPressed: list.focusRow(0)
    }
    RowList {
        id: list

        objectName: "rows"
        anchors {
            top: search.bottom
            bottom: bar.top
        }
        width: parent.width
        u: page.u
        currentIndex: 0
        // The round button reaches over the list; its last row stays clear.
        footer: Item {
            width: 1
            height: 14 * page.u
        }
        rows: page.searching ? overview.present(Places.search(search.text)).map(e => page.row(e, qsTr("Found"))) : [].concat(...Places.grouped(overview.present(Places.everything())).map(g => g.entries.map(e => page.row(e, g.title))))
    }
    Item {
        anchors.fill: list

        EmptyNote {
            objectName: "noResults"
            u: page.u
            visible: page.searching && list.count === 0
            title: qsTr("Nothing found")
            text: qsTr("Try another word, like Wi-Fi, letters or PIN")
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
                id: "frames",
                icon: "apps",
                name: qsTr("Frames")
            },
            {
                id: "search",
                icon: "search",
                name: qsTr("Search"),
                main: true
            },
            {
                id: "more",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "frames")
                page.app.minimizeRequested();
            else if (id === "search")
                search.start("");
            else
                page.showMore();
        }
    }
}
