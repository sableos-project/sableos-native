pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Hosts.js" as Hosts
import "ui"
import "ui/Look.js" as Look

// The servers the owner keeps. Enter connects in a session of its own, E
// edits, D takes one off, N adds one.
SablePage {
    id: page

    property var app
    readonly property var hosts: Hosts.read(app.hosts.value)

    objectName: "hostsPage"

    function connect(host) {
        app.newSession(Hosts.connect(host));
        pageStack.pop();
    }

    function edit(index) {
        pageStack.push(Qt.resolvedUrl("HostPage.qml"), {
            app: app,
            index: index
        });
    }

    function remove(index) {
        app.hosts.value = JSON.stringify(hosts.filter((h, i) => i !== index));
        page.forceActiveFocus();
    }

    function actions(index) {
        return [
            {
                icon: "terminal",
                name: qsTr("Connect"),
                act: () => connect(hosts[index])
            },
            {
                icon: "lock",
                name: qsTr("Sign in without a password"),
                act: () => {
                    app.newSession(Hosts.trust(hosts[index]));
                    pageStack.pop();
                }
            },
            {
                icon: "edit",
                name: qsTr("Edit"),
                act: () => edit(index)
            },
            {
                icon: "delete",
                name: qsTr("Remove"),
                act: () => remove(index)
            }
        ];
    }

    keyed: event => {
        const index = list.activeFocus ? list.currentIndex : -1;
        switch (event.key) {
        case Qt.Key_Down:
            if (list.activeFocus || list.count === 0)
                return false;
            list.currentIndex = 0;
            list.forceActiveFocus();
            list.currentItem.forceActiveFocus();
            return true;
        case Qt.Key_N:
            edit(-1);
            return true;
        case Qt.Key_E:
            if (index >= 0)
                edit(index);
            return index >= 0;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (index >= 0)
                remove(index);
            return index >= 0;
        case Qt.Key_Menu:
            if (index >= 0)
                menu.show(Hosts.label(hosts[index]), actions(index));
            return index >= 0;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Saved hosts")
    }
    Item {
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "hosts"
            anchors.fill: parent
            model: page.hosts
            currentIndex: -1
            delegate: ListRow {
                required property var modelData
                required property int index

                objectName: "hostRow"
                width: list.width
                u: page.u
                title: Hosts.label(modelData)
                detail: Hosts.detail(modelData)
                onClicked: page.connect(modelData)
                onMenuRequested: page.menu.show(title, page.actions(index))
            }
        }
        EmptyNote {
            u: page.u
            visible: list.count === 0
            title: qsTr("No saved hosts")
            text: qsTr("Press N to add a computer you reach over SSH.")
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
                id: "new",
                icon: "add",
                name: qsTr("Add a host"),
                main: true
            }
        ]
        onPicked: page.edit(-1)
    }
}
