pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// Work: what it is before there is one, its PIN while paused, and while it
// is on its apps and settings.
SablePage {
    id: page

    property var app
    readonly property var work: app.work
    // The PIN typed first while one is made or changed.
    property string first
    property string old
    property bool making: false
    property bool changing: false
    readonly property bool asking: making || changing || (work.made && !work.on)
    readonly property var rows: _rows(work)
    readonly property var pauses: [
        {
            id: "never",
            name: qsTr("Only when I pause it")
        },
        {
            id: "lock",
            name: qsTr("When the phone locks")
        }
    ].concat(["16", "17", "18", "19", "20", "22"].map(hour => ({
                id: hour,
                name: qsTr("Every day at %1:00").arg(hour)
            })))

    objectName: "workPage"

    function _rows(work) {
        if (!work.on)
            return [];
        const apps = work.apps.map(a => ({
                    group: qsTr("Work apps"),
                    icon: {
                        "shipwright-pacific": "network",
                        "files": "folder",
                        "notes": "edit"
                    }[a.id] || "apps",
                    title: qsTr("Work %1").arg(a.name),
                    detail: a.in ? "" : qsTr("Not in Work"),
                    act: () => a.in ? app.start("work-" + a.id) : app.setApp(a, true),
                    more: () => [
                            {
                                icon: a.in ? "delete" : "add",
                                name: a.in ? qsTr("Take out of Work") : qsTr("Put in Work"),
                                act: () => app.setApp(a, !a.in)
                            }
                        ]
                }));
        const group = qsTr("Settings");
        const pause = pauses.find(p => p.id === work.pause);
        return apps.concat([
            {
                group,
                icon: "clock",
                title: qsTr("Pause by itself"),
                detail: pause ? pause.name : "",
                act: choosePause
            },
            {
                group,
                icon: "folder",
                title: qsTr("My Downloads in Work"),
                detail: work.personal ? qsTr("To read, in Downloads, Personal") : qsTr("Work apps do not see them"),
                on: work.personal,
                act: () => app.setPersonal(!work.personal)
            },
            {
                group,
                icon: "lock",
                title: qsTr("Change the Work PIN"),
                detail: "",
                act: () => page.changing = true
            },
            {
                group,
                icon: "delete",
                title: qsTr("Remove Work"),
                detail: qsTr("Deletes its apps, notes and files"),
                act: confirmRemoval
            }
        ]);
    }

    function choosePause() {
        page.menu.show(qsTr("Pause by itself"), pauses.map(p => ({
                    icon: p.id === work.pause ? "check" : "clock",
                    name: p.name,
                    act: () => app.setPause(p.id)
                })));
        page.menu.current = pauses.findIndex(p => p.id === work.pause);
    }
    function confirmRemoval() {
        page.menu.show(qsTr("Everything in Work will be gone"), [
            {
                icon: "close",
                name: qsTr("Keep Work"),
                act: () => {}
            },
            {
                icon: "delete",
                name: qsTr("Remove Work"),
                act: () => app.remove()
            }
        ]);
    }

    // What the PIN pad asks for now.
    function _title() {
        if (changing)
            return !old ? qsTr("The Work PIN now") : !first ? qsTr("A new Work PIN") : qsTr("The new PIN again");
        if (making)
            return !first ? qsTr("A PIN for Work") : qsTr("The PIN again");
        return qsTr("Work is paused");
    }
    function _text() {
        if (changing && !old)
            return qsTr("Then Enter.");
        if ((making || changing) && !first)
            return qsTr("Six digits or more, and not your phone's PIN. Longer is safer. It cannot be recovered.");
        if (making || changing)
            return qsTr("Then Enter.");
        return qsTr("Its PIN, then Enter, turns it on.");
    }
    property string mismatch

    function given(pin) {
        mismatch = "";
        if (changing && !old) {
            old = pin;
        } else if ((making || changing) && !first) {
            first = pin;
        } else if ((making || changing) && first !== pin) {
            first = "";
            mismatch = qsTr("The two were not the same. Choose one again.");
        } else if (making) {
            app.make(pin);
            stopAsking();
        } else if (changing) {
            const before = old;
            stopAsking();
            app.changePin(before, pin, why => said.text = why || qsTr("The Work PIN is changed."));
        } else {
            app.open(pin);
        }
    }
    function stopAsking() {
        making = changing = false;
        first = old = mismatch = "";
    }

    function focusFirst() {
        if (asking) {
            pin.forceActiveFocus();
        } else if (rows.length > 0) {
            list.currentIndex = 0;
            list.forceActiveFocus();
            if (list.currentItem)
                list.currentItem.forceActiveFocus();
        } else {
            page.forceActiveFocus();
        }
    }

    readonly property string _place: asking ? "pin" : work.on ? "on" : "none"
    on_PlaceChanged: {
        said.text = "";
        page.menu.close();
        Qt.callLater(focusFirst);
    }
    onStatusChanged: if (status === PageStatus.Active)
        focusFirst()

    // Back leaves the PIN pad first.
    backNavigation: !making && !changing
    Keys.onEscapePressed: event => {
        event.accepted = making || changing;
        if (event.accepted)
            stopAsking();
    }
    keyed: event => {
        if (event.key === Qt.Key_Back && (making || changing)) {
            stopAsking();
            return true;
        }
        if (asking)
            return false;
        if (!work.made) {
            if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter)
                return false;
            if (!app.busy)
                making = true;
            return true;
        }
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_P:
            app.pause();
            return true;
        case Qt.Key_Menu:
            menu.show(row ? row.title : "", (row && row.more ? row.more() : []).concat([
                {
                    icon: "pause",
                    name: qsTr("Pause Work"),
                    act: () => app.pause()
                }
            ]));
            return true;
        }
        return false;
    }

    PinEntry {
        id: pin

        objectName: "pin"
        anchors.fill: parent
        visible: page.app.loaded && page.asking
        focus: visible
        u: page.u
        icon: "briefcase"
        least: 6
        title: page._title()
        text: page._text()
        refusal: page.mismatch || (page.making || page.changing ? "" : page.app.refusal)
        busy: page.app.busy
        onEntered: secret => page.given(secret)
    }
    // Before there is a Work space.
    Item {
        objectName: "welcome"
        anchors.fill: parent
        visible: page.app.loaded && !page.asking && !page.work.made

        TitleBar {
            id: heading

            width: parent.width
            u: page.u
            title: qsTr("Spaces")
        }
        Column {
            anchors {
                top: heading.bottom
                topMargin: 14 * page.u
            }
            x: 16 * page.u
            width: parent.width - 2 * x
            spacing: 12 * page.u

            Text {
                width: parent.width
                wrapMode: Text.Wrap
                text: page.app.busy ? qsTr("Making your Work space") : qsTr("A Work space for a second Browser, Files and Notes")
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 20 * page.u
            }
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                text: page.app.refusal || page.app.problem || qsTr("They have their own sign-ins, notes and files, apart from your own. All of it is encrypted with a PIN of its own, and shut while Work is paused.")
                color: page.app.refusal || page.app.problem ? Look.alert : Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * page.u
            }
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                text: qsTr("Mail, Calendar and Contacts are not part of it.")
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * page.u
            }
            Rectangle {
                width: parent.width
                height: 46 * page.u
                color: Look.accent
                visible: !page.app.busy

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Make a Work space")
                    color: Look.black
                    font.family: Theme.fontFamily
                    font.pixelSize: 17 * page.u
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    objectName: "makeButton"
                    anchors.fill: parent
                    onClicked: page.making = true
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("Make a Work space")
                    Accessible.onPressAction: clicked(null)
                }
            }
        }
    }
    Item {
        anchors.fill: parent
        visible: !page.asking && page.work.on

        TitleBar {
            id: title

            width: parent.width
            u: page.u
            title: qsTr("Work is on")
            icon: "pause"
            iconName: qsTr("Pause Work")
            onIconClicked: page.app.pause()
        }
        Text {
            id: said

            objectName: "said"
            anchors.top: title.bottom
            x: 16 * page.u
            width: parent.width - 2 * x
            height: text === "" ? 0 : contentHeight + 12 * page.u
            verticalAlignment: Text.AlignVCenter
            visible: text !== ""
            wrapMode: Text.Wrap
            color: Look.accent
            font.family: Theme.fontFamily
            font.pixelSize: 14 * page.u
        }
        SilicaListView {
            id: list

            objectName: "rows"
            anchors {
                top: said.bottom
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

                objectName: "row"
                width: list.width
                contentHeight: 50 * page.u
                u: page.u
                lead: 56
                title: modelData.title
                detail: modelData.detail
                trailing: modelData.on === undefined ? "" : modelData.on ? qsTr("On") : qsTr("Off")
                trailingColor: modelData.on ? Look.accent : Look.muted
                onClicked: modelData.act()
                onMenuRequested: if (modelData.more)
                    page.menu.show(modelData.title, modelData.more())

                SableIcon {
                    x: 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    name: row.modelData.icon
                    size: 26 * page.u
                    color: row.modelData.icon === "delete" ? Look.alert : Look.ink
                }
            }
        }
    }
}
