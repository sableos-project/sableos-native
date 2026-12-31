pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// Closed: the PIN. Open: every app, those with a rule first. Typing finds an
// app, Enter opens a private one or shows what can be done, Menu always
// does.
SablePage {
    id: page

    property var app
    readonly property bool open: app.open
    readonly property var rows: _rows(app.apps, search.text)

    objectName: "vaultPage"

    function _rows(apps, text) {
        const words = text.toLowerCase();
        const rank = a => a.private ? 0 : a.frozen ? 1 : a.asleep ? 2 : a.offline ? 3 : a.guarded ? 4 : 5;
        const names = [qsTr("Private"), qsTr("Put away"), qsTr("Asleep"), qsTr("Offline"), qsTr("Asking for the PIN"), qsTr("Other apps")];
        return apps.filter(a => a.name.toLowerCase().split(" ").some(w => w.startsWith(words)) || a.name.toLowerCase().startsWith(words)).map(a => Object.assign({
                group: names[rank(a)],
                rank: rank(a)
            }, a)).sort((a, b) => a.rank - b.rank || a.name.localeCompare(b.name));
    }

    function modes() {
        pageStack.push(Qt.resolvedUrl("ModesPage.qml"), {
            app: app
        });
    }

    Connections {
        target: page.app

        function onKept(app) {
            page.menu.show(app.name, page.choices(app));
        }
    }

    function detail(a) {
        return [a.guarded ? qsTr("Asks for the PIN") : "", a.private ? qsTr("Private") : "", a.frozen ? qsTr("Put away") : "", a.paused ? qsTr("Paused") : "", a.asleep ? qsTr("Asleep") : "", a.offline ? qsTr("Offline") : ""].filter(t => t).join(", ");
    }

    function choices(a) {
        const guard = {
            icon: a.guarded ? "unlock" : "lock",
            name: a.guarded ? qsTr("Stop asking for the PIN") : qsTr("Ask for the PIN"),
            act: () => app.set(a, "guarded", !a.guarded)
        };
        if (a.needed)
            return [guard, modesItem, lockItem];
        return [a.private && !a.frozen && !a.paused ? {
                icon: "open-book",
                name: qsTr("Open"),
                act: () => app.start(a)
            } : null, guard,
            {
                icon: a.private ? "show" : "hidden",
                name: a.private ? qsTr("No longer private") : qsTr("Make private"),
                act: () => app.set(a, "private", !a.private)
            },
            a.network ? {
                icon: a.offline ? "network" : "offline",
                name: a.offline ? qsTr("Allow the network") : qsTr("Keep offline"),
                act: () => app.set(a, "offline", !a.offline)
            } : null, a.sleeps ? {
                icon: a.asleep ? "sun" : "moon",
                name: a.asleep ? qsTr("Let it run in the background") : qsTr("Put to sleep"),
                act: () => app.set(a, "asleep", !a.asleep)
            } : null,
            {
                icon: a.frozen ? "apps" : "frozen",
                name: a.frozen ? qsTr("Bring back") : qsTr("Put away"),
                act: () => app.set(a, "frozen", !a.frozen)
            },
            a.id.startsWith("deckard.") ? {
                icon: "document",
                name: qsTr("App security"),
                act: () => pageStack.push(Qt.resolvedUrl("SecurityPage.qml"), {
                        app: app,
                        entry: a
                    })
            } : null, modesItem, lockItem];
    }
    readonly property var modesItem: ({
            icon: "pause",
            name: qsTr("Focus and Student mode"),
            act: () => modes()
        })
    readonly property var lockItem: ({
            icon: "lock",
            name: qsTr("Lock Vault"),
            act: () => app.lock()
        })

    onOpenChanged: {
        search.clear();
        page.menu.close();
        Qt.callLater(focusFirst);
    }

    function focusFirst() {
        if (!open)
            pin.forceActiveFocus();
        else if (rows.length > 0)
            focusRow(0);
        else
            page.forceActiveFocus();
    }
    function focusRow(index) {
        list.currentIndex = index;
        list.forceActiveFocus();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    onStatusChanged: if (status === PageStatus.Active)
        focusFirst()

    keyed: event => {
        if (!open)
            return false;
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        if (event.key === Qt.Key_Menu) {
            page.menu.show(row ? row.name : "", row ? choices(row) : [modesItem, lockItem]);
            return true;
        }
        if (/^[a-z0-9]$/i.test(event.text) && !(event.modifiers & Qt.ControlModifier)) {
            search.start(event.text);
            return true;
        }
        if (event.key === Qt.Key_Down && !row && rows.length > 0) {
            focusRow(0);
            return true;
        }
        return false;
    }

    PinEntry {
        id: pin

        objectName: "pin"
        anchors.fill: parent
        visible: page.app.loaded && !page.open
        focus: visible
        u: page.u
        icon: "vault"
        title: qsTr("Vault")
        text: digits ? qsTr("Your phone's PIN, then Enter. It locks again with the phone.") : qsTr("Your phone's password. It locks again with the phone.")
        refusal: page.app.refusal
        busy: page.app.busy
        digits: page.app.pin
        onEntered: secret => page.app.unlock(secret)
    }
    Item {
        anchors.fill: parent
        visible: page.open

        TitleBar {
            id: title

            width: parent.width
            u: page.u
            title: qsTr("Vault")
            icon: "lock"
            iconName: qsTr("Lock Vault")
            onIconClicked: page.app.lock()
            icon2: "pause"
            icon2Name: qsTr("Focus and Student mode")
            onIcon2Clicked: page.modes()
        }
        SearchBar {
            id: search

            anchors.top: title.bottom
            width: parent.width
            u: page.u
            prompt: qsTr("Find an app")
            onEntered: if (page.rows.length > 0)
                page.focusRow(0)
            onClosed: page.focusFirst()
        }
        SilicaListView {
            id: list

            objectName: "apps"
            anchors {
                top: search.bottom
                bottom: parent.bottom
            }
            width: parent.width
            clip: true
            model: page.rows
            section.property: "group"
            section.delegate: ListHeading {
                required property string section

                width: list.width
                u: page.u
                text: section
            }
            delegate: ListRow {
                id: row

                required property var modelData

                objectName: "appRow"
                width: list.width
                contentHeight: 50 * page.u
                u: page.u
                lead: 60
                tail: 16
                title: modelData.name
                detail: page.detail(modelData)
                detailColor: Look.accent
                onClicked: {
                    if (modelData.private && !modelData.frozen && !modelData.paused)
                        page.app.start(modelData);
                    else
                        page.menu.show(modelData.name, page.choices(modelData));
                }
                onMenuRequested: page.menu.show(modelData.name, page.choices(modelData))

                Image {
                    id: picture

                    x: 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    width: 30 * page.u
                    height: width
                    sourceSize: Qt.size(width, height)
                    source: row.modelData.icon.startsWith("file:") || row.modelData.icon.startsWith("qrc:") ? row.modelData.icon : row.modelData.icon.startsWith("/") ? "file://" + row.modelData.icon : ""
                    opacity: row.modelData.frozen ? 0.4 : 1
                }
                SableIcon {
                    visible: picture.status !== Image.Ready
                    anchors.centerIn: picture
                    name: "apps"
                    size: 26 * page.u
                    color: Look.muted
                }
            }
        }
    }
}
