pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "Merge.js" as Merge
import "People.js" as People
import "ui"
import "ui/Look.js" as Look

// Contacts from a .vcf file: the files there are, then who is in one, with
// the new ones ticked. Enter opens a file or ticks a person, A ticks all or
// none, I imports.
SablePage {
    id: page

    property var desk
    property string path // a file shared with the app, opened at once
    property string fileName
    property var files: []
    property var people: [] // in the file
    property var plan: []
    readonly property var book: desk.contacts
    readonly property bool allowed: desk.host.hasContactsPermission
    // By row of the plan; a new object for each change.
    property var picked: ({})
    property bool loading: true
    property string problem
    readonly property bool choosing: path !== ""
    readonly property int count: plan.filter((p, i) => picked[i]).length
    readonly property bool all: plan.every((p, i) => p.kind === "known" || picked[i])

    objectName: "importPage"
    Component.onCompleted: path !== "" ? open(path) : look()

    function look() {
        path = "";
        people = [];
        plan = [];
        loading = true;
        problem = "";
        desk.host.files.ask("Files", "", [], json => {
            files = JSON.parse(json);
            loading = false;
        }, failed);
    }

    function failed() {
        loading = false;
        problem = qsTr("This file could not be read");
    }

    function open(file) {
        path = file;
        fileName = file.substring(file.lastIndexOf("/") + 1);
        loading = true;
        problem = "";
        desk.host.files.ask("Read", "s", [file], json => {
            people = JSON.parse(json);
            sort();
            loading = false;
        }, failed);
    }

    // The address book may only now have been read, or changed since.
    onBookChanged: if (!saver.running && people.length > 0)
        sort()

    function sort() {
        plan = Merge.importPlan(people, book);
        pickAll(true);
        list.currentIndex = -1;
        list.positionViewAtBeginning();
        page.forceActiveFocus();
    }

    function pickAll(on) {
        const next = {};
        plan.forEach((p, i) => next[i] = on && p.kind !== "known");
        picked = next;
    }

    function pick(row) {
        if (saver.running || plan[row].kind === "known")
            return;
        picked = Object.assign({}, picked, {
            [row]: !picked[row]
        });
    }

    function save() {
        if (count === 0 || saver.running || !allowed)
            return;
        saver.run(plan.filter((p, i) => picked[i]).map(p => p.contact ? {
                kind: "updated",
                id: p.contact.id,
                act: () => Contacts.updateContact(p.contact.id, p.data)
            } : {
                kind: "added",
                act: () => Contacts.createContact(p.data)
            }));
    }

    function what(entry) {
        switch (entry.kind) {
        case "known":
            return qsTr("Nothing new");
        case "more":
            return entry.added === 0 ? qsTr("Adds details") : entry.added === 1 ? qsTr("Adds 1 number or address") : qsTr("Adds %1 numbers or addresses").arg(entry.added);
        }
        const values = entry.data.phones.concat(entry.data.emails).map(e => e.value);
        return values.length > 1 ? qsTr("%1 and %2 more").arg(values[0]).arg(values.length - 1) : values[0] || "";
    }

    function section(kind) {
        return kind === "new" ? qsTr("New") : kind === "more" ? qsTr("Added to people you have") : qsTr("Already in Contacts");
    }

    function persons(n) {
        return n === 1 ? qsTr("1 person") : qsTr("%1 people").arg(n);
    }

    function enterList() {
        if (list.count === 0)
            return;
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    keyed: event => {
        if (saver.running)
            return true;
        switch (event.key) {
        case Qt.Key_Down:
            if (list.activeFocus)
                return false;
            enterList();
            return true;
        case Qt.Key_Space:
            if (choosing && list.activeFocus && list.currentIndex >= 0)
                pick(list.currentIndex);
            return true;
        case Qt.Key_A:
            if (choosing)
                pickAll(!all);
            return true;
        case Qt.Key_I:
            save();
            return true;
        }
        return false;
    }

    Saver {
        id: saver

        onFinished: all => {
            if (all) {
                Notices.show(done === 1 ? qsTr("1 contact saved") : qsTr("%1 contacts saved").arg(done));
                pageStack.pop();
                return;
            }
            Notices.show(qsTr("%1 of %2 saved, then Contacts stopped answering").arg(done).arg(total));
            // Those saved count as known now.
            page.open(page.path);
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.choosing ? page.fileName : qsTr("Import contacts")
        note: saver.running ? qsTr("%1 of %2").arg(saver.done).arg(saver.total) : page.choosing && page.plan.length > 0 ? page.persons(page.plan.length) : ""
    }
    Rectangle {
        anchors.bottom: title.bottom
        width: parent.width * (saver.total > 0 ? saver.done / saver.total : 0)
        height: 3 * page.u
        color: Look.accent
        visible: saver.running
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
        model: page.loading || !page.allowed ? [] : page.choosing ? page.plan : page.files
        section.property: page.choosing ? "kind" : ""
        section.delegate: ListHeading {
            required property string section

            width: list.width
            u: page.u
            text: page.section(section)
        }
        delegate: PickRow {
            id: row

            required property int index
            required property var modelData
            readonly property bool person: page.choosing

            objectName: "importRow"
            width: list.width
            u: page.u
            opacity: person && modelData.kind === "known" ? 0.6 : 1
            picked: person && page.picked[index] === true
            fixed: person && modelData.kind === "known"
            title: modelData.name
            detail: person ? (modelData.kind ? page.what(modelData) : "") : modelData.people === undefined ? "" : page.persons(modelData.people) + ", " + modelData.folder
            onClicked: person ? page.pick(index) : page.open(modelData.path)

            // A file rather than a person.
            Rectangle {
                anchors.fill: icon
                color: row.lit ? Look.raised : Look.black
                visible: icon.visible
            }
            SableIcon {
                id: icon

                x: 16 * page.u
                y: (row.contentHeight - height) / 2
                visible: !row.person
                name: "book"
                size: 24 * page.u
            }
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: !page.allowed ? qsTr("Contacts access is off") : page.loading ? qsTr("Reading") : page.problem !== "" ? page.problem : page.choosing ? qsTr("Nobody is in this file") : qsTr("No contact files yet")
        text: !page.allowed ? qsTr("Allow it in Settings, under this app.") : page.loading || page.problem !== "" || page.choosing ? "" : qsTr("Export your contacts as a .vcf file and put it in Downloads or Documents.")
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: page.choosing ? [
            {
                id: "back",
                icon: "back",
                name: qsTr("Cancel"),
                off: saver.running
            },
            {
                id: "save",
                icon: "check",
                name: qsTr("Import %1").arg(page.count),
                off: page.count === 0 || saver.running
            },
            {
                id: "all",
                icon: page.all ? "unticked" : "ticked",
                name: page.all ? qsTr("None") : qsTr("All"),
                off: saver.running || page.plan.length === 0
            }
        ] : [
            {
                id: "back",
                icon: "back",
                name: qsTr("Cancel")
            }
        ]
        onPicked: id => id === "save" ? page.save() : id === "all" ? page.pickAll(!page.all) : pageStack.pop()
    }
}
