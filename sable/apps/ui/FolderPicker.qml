pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Look.js" as Look

// Adds folders and files to a list a service of SableOS keeps: a page for
// each folder, on its Look, Add and Remove (sabled's `chosen.rs`). The first,
// with no path, has the places to look in and what was added.
SablePage {
    id: page

    property var service // a Service
    property string path
    property string heading // the first page's title
    property string about // what to do there
    property string none // when a folder has nothing in it to add
    property string icon: "file" // for a file
    property var changed: () => {}
    property var seen: null
    readonly property bool first: path === ""
    readonly property var rows: {
        if (!seen)
            return [];
        const row = (more, r) => Object.assign({}, r, more);
        if (!first)
            return seen.rows;
        const places = seen.rows.map((r, i) => row({
                name: i === 0 ? qsTr("Phone") : r.name,
                icon: i === 0 ? "storage" : "card",
                place: true
            }, r));
        return places.concat(seen.added.map(r => row({
                detail: r.path.substring(0, r.path.lastIndexOf("/")),
                added: true
            }, r)));
    }
    readonly property bool canAdd: seen !== null && seen.whole && (!seen.listed || seen.chosen)
    property string problem

    objectName: "folderPicker"
    onStatusChanged: if (status === PageStatus.Active)
        load()

    function load() {
        service.ask("Look", "s", [path], json => {
            const at = Math.max(0, list.currentIndex);
            seen = JSON.parse(json);
            focusRow(Math.min(at, list.count - 1));
        }, fail);
    }

    function fail(name, words) {
        problem = String(words || name);
    }

    function focusRow(index) {
        if (index < 0)
            return page.forceActiveFocus();
        list.currentIndex = index;
        list.positionViewAtIndex(index, ListView.Contain);
        list.forceLayout();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    // Adds what is not in the list, or takes off what was added.
    function toggle(row) {
        problem = "";
        if (row.listed && !row.chosen) {
            problem = qsTr("This is in the list already");
            return;
        }
        service.ask(row.chosen ? "Remove" : "Add", "s", [row.path], () => {
            load();
            changed();
        }, fail);
    }

    function toggleThis() {
        if (canAdd)
            toggle({
                path: path,
                chosen: seen.chosen,
                listed: seen.listed
            });
    }

    function open(row) {
        if (!row.folder)
            return toggle(row);
        pageStack.push(Qt.resolvedUrl("FolderPicker.qml"), {
            service: service,
            path: row.path,
            heading: row.name,
            none: none,
            icon: icon,
            changed: changed
        });
    }

    keyed: event => {
        const row = list.currentIndex >= 0 ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_A:
            toggleThis();
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (row && row.chosen)
                toggle(row);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.heading
        note: page.first || !page.seen ? "" : page.seen.chosen ? qsTr("Added") : page.seen.listed ? qsTr("In the list") : ""
    }
    Item {
        id: words

        anchors.top: title.bottom
        width: parent.width
        height: said.text === "" ? 0 : said.height + 10 * page.u

        Text {
            id: said

            objectName: "about"
            x: 16 * page.u
            width: parent.width - 2 * x
            text: page.problem !== "" ? page.problem : page.about
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: page.problem !== "" ? Look.alert : Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 14 * page.u
        }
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

            objectName: "rows"
            anchors.fill: parent
            model: page.rows
            currentIndex: -1
            delegate: ListRow {
                id: row

                required property var modelData

                objectName: "folderRow"
                width: list.width
                contentHeight: (modelData.detail ? 56 : 48) * page.u
                u: page.u
                lead: 54
                title: modelData.name
                detail: modelData.detail || ""
                trailing: modelData.place ? "" : modelData.chosen ? qsTr("Added") : modelData.listed ? qsTr("In the list") : ""
                trailingColor: modelData.chosen ? Look.accent : Look.muted
                onClicked: page.open(modelData)

                SableIcon {
                    x: 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    name: row.modelData.icon || (row.modelData.folder ? "folder" : page.icon)
                    size: 24 * page.u
                    color: row.modelData.listed && !row.modelData.place ? Look.accent : Look.ink
                }
            }
        }
        EmptyNote {
            u: page.u
            visible: page.seen !== null && list.count === 0
            title: qsTr("Nothing here")
            text: page.none
        }
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        height: page.first ? 0 : 48 * page.u
        visible: !page.first
        u: page.u
        actions: [
            {
                id: "this",
                icon: page.seen && page.seen.chosen ? "close" : "add",
                name: page.seen && page.seen.chosen ? qsTr("A: take this folder off") : qsTr("A: add this folder"),
                off: !page.canAdd
            }
        ]
        onPicked: page.toggleThis()
    }
}
