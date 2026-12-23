pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "Merge.js" as Merge
import "ui"
import "ui/Look.js" as Look

// Contacts that look like one person, those that surely are ticked. Enter
// ticks, Menu or a hold shows what a merge joins, M merges, after asking.
SablePage {
    id: page

    property var desk
    property var groups: []
    property var picked: ({})
    readonly property int count: groups.filter((g, i) => picked[i]).length
    readonly property bool all: groups.every((g, i) => picked[i])

    objectName: "mergePage"

    function look() {
        groups = Merge.duplicates(desk.contacts);
        const next = {};
        groups.forEach((g, i) => next[i] = g.sure);
        picked = next;
    }

    function pick(row) {
        if (!saver.running)
            picked = Object.assign({}, picked, {
                [row]: !picked[row]
            });
    }

    function pickAll(on) {
        const next = {};
        groups.forEach((g, i) => next[i] = on);
        picked = next;
    }

    function ask() {
        if (count === 0 || saver.running)
            return;
        menu.show(qsTr("This cannot be undone"), [
            {
                icon: "check",
                name: count === 1 ? qsTr("Merge 1 person") : qsTr("Merge %1 people").arg(count),
                act: () => merge()
            },
            {
                icon: "close",
                name: qsTr("Cancel"),
                act: () => {}
            }
        ]);
    }

    // The one that stays has everything before another goes.
    function merge() {
        saver.run([].concat(...groups.filter((g, i) => picked[i]).map(g => [
                {
                    kind: "updated",
                    id: g.people[0].id,
                    act: () => Contacts.updateContact(g.people[0].id, g.data)
                }
            ].concat(g.people.slice(1).map(c => ({
                        kind: "deleted",
                        id: c.id,
                        act: () => Contacts.deleteContact(c.id)
                    }))))));
    }

    function detail(group) {
        const names = group.people.map(c => c.name).filter((n, i, all) => all.indexOf(n) === i);
        const contacts = qsTr("%1 contacts").arg(group.people.length);
        return names.length > 1 ? names.join(", ") : contacts + ", " + group.data.phones.concat(group.data.emails).map(e => e.value).join(", ");
    }

    // What the merged contact will have; a press opens one of the contacts.
    function show(group) {
        menu.show(group.data.name, group.people.map(c => ({
                    icon: "book",
                    name: c.name + "  " + (Phone.format(c.phone) || c.email || ""),
                    act: () => desk.openPerson(c)
                })));
    }

    function enterList() {
        if (list.count === 0)
            return;
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    onStatusChanged: if (status === PageStatus.Activating && !saver.running)
        look()
    keyed: event => {
        if (saver.running)
            return true;
        const on = list.activeFocus && list.currentIndex >= 0;
        switch (event.key) {
        case Qt.Key_Down:
            if (on)
                return false;
            enterList();
            return true;
        case Qt.Key_Space:
            if (on)
                pick(list.currentIndex);
            return true;
        case Qt.Key_A:
            pickAll(!all);
            return true;
        case Qt.Key_M:
            ask();
            return true;
        case Qt.Key_Menu:
            if (on)
                show(groups[list.currentIndex]);
            return true;
        }
        return false;
    }

    Saver {
        id: saver

        onFinished: all => {
            Notices.show(all ? qsTr("Merged") : qsTr("Contacts stopped answering. What is left is listed."));
            // The address book is read again behind the last change.
            again.start();
        }
    }
    Timer {
        id: again

        interval: 500
        onTriggered: page.look()
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Merge duplicates")
        note: saver.running ? qsTr("%1 of %2").arg(saver.done).arg(saver.total) : page.groups.length > 0 ? page.groups.length : ""
    }
    SilicaListView {
        id: list

        objectName: "list"
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        currentIndex: -1
        model: page.groups
        section.property: "sure"
        section.delegate: ListHeading {
            required property string section

            width: list.width
            u: page.u
            text: section === "true" ? qsTr("The same person") : qsTr("Maybe the same person")
        }
        delegate: PickRow {
            required property int index
            required property var modelData

            objectName: "mergeRow"
            width: list.width
            u: page.u
            picked: page.picked[index] === true
            title: modelData.data.name
            detail: page.detail(modelData)
            onClicked: page.pick(index)
            onMenuRequested: page.show(modelData)
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: qsTr("No duplicates")
        text: qsTr("Contacts with the same name, number or address would be here.")
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "back",
                icon: "back",
                name: qsTr("Back"),
                off: saver.running
            },
            {
                id: "merge",
                icon: "check",
                name: qsTr("Merge %1").arg(page.count),
                off: page.count === 0 || saver.running
            },
            {
                id: "all",
                icon: page.all ? "unticked" : "ticked",
                name: page.all ? qsTr("None") : qsTr("All"),
                off: saver.running || page.groups.length === 0
            }
        ]
        onPicked: id => id === "merge" ? page.ask() : id === "all" ? page.pickAll(!page.all) : pageStack.pop()
    }
}
