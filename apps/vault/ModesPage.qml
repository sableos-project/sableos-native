pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// Focus mode, which pauses the apps chosen for it, and Student mode, which
// at its times pauses all but the allowed ones. A time steps by a quarter of
// an hour, or is typed as four digits.
SablePage {
    id: page

    property var app
    readonly property var focused: app.focusMode
    readonly property var student: app.student
    readonly property var kinds: [
        {
            name: qsTr("Weekdays"),
            days: [1, 2, 3, 4, 5]
        },
        {
            name: qsTr("Every day"),
            days: [0, 1, 2, 3, 4, 5, 6]
        },
        {
            name: qsTr("Weekends"),
            days: [0, 6]
        }
    ]
    readonly property int kind: Math.max(0, kinds.findIndex(k => k.days.join() === student.days.join()))

    objectName: "modesPage"

    function clock(minutes) {
        return Format.formatDate(new Date(2000, 0, 1, Math.floor(minutes / 60), minutes % 60), Formatter.TimeValue);
    }
    function study(change) {
        app.setModes(focused, Object.assign({}, student, change));
    }
    function moved(minutes, by) {
        const step = 15;
        return ((Math.floor(minutes / step) + (by > 0 ? 1 : minutes % step ? 0 : -1)) * step + 1440) % 1440;
    }
    function typed(digits, key) {
        const hour = Number(digits.slice(0, 2)), minute = Number(digits.slice(2));
        if (hour < 24 && minute < 60)
            study({
                [key]: hour * 60 + minute
            });
    }
    function choose(mode) {
        pageStack.push(Qt.resolvedUrl("ChoosePage.qml"), {
            app: app,
            mode: mode
        });
    }

    onStatusChanged: if (status === PageStatus.Active && !page.focusItem)
        focusRow.forceActiveFocus()

    property Item focusItem: null

    // Vault locked, with the phone or from elsewhere.
    Connections {
        target: page.app

        function onOpenChanged() {
            if (!page.app.open)
                pageStack.pop(pageStack.find(p => p.objectName === "vaultPage"), PageStackAction.Immediate);
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Focus and Student mode")
    }
    SilicaFlickable {
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: rows.height
        clip: true

        Column {
            id: rows

            width: parent.width

            ToggleRow {
                id: focusRow

                objectName: "focus"
                width: parent.width
                contentHeight: 58 * u
                u: page.u
                title: qsTr("Focus mode")
                detail: on ? qsTr("The chosen apps are paused") : qsTr("Pauses the apps you choose, until you turn it off")
                on: page.focused.on
                KeyNavigation.down: focusApps
                onToggled: on => {
                    page.app.setModes(Object.assign({}, page.focused, {
                        on: on
                    }), page.student);
                    if (on && page.focused.apps.length === 0)
                        page.choose("focus");
                }
            }
            ListRow {
                id: focusApps

                objectName: "focusApps"
                width: parent.width
                contentHeight: 48 * u
                u: page.u
                title: qsTr("Apps to pause")
                trailing: String(page.focused.apps.length)
                KeyNavigation.down: studentRow
                onClicked: page.choose("focus")
            }
            ToggleRow {
                id: studentRow

                objectName: "student"
                width: parent.width
                contentHeight: 58 * u
                u: page.u
                title: qsTr("Student mode")
                detail: page.app.studying ? qsTr("On now: only the allowed apps open") : qsTr("At its times only the allowed apps open")
                on: page.student.on
                KeyNavigation.down: allowed
                onToggled: on => page.study({
                        on: on
                    })
            }
            ListRow {
                id: allowed

                objectName: "allowed"
                width: parent.width
                contentHeight: 48 * u
                u: page.u
                title: qsTr("Allowed apps")
                trailing: String(page.student.allowed.length)
                KeyNavigation.down: from
                onClicked: page.choose("student")
            }
            StepRow {
                id: from

                objectName: "from"
                width: parent.width
                u: page.u
                title: qsTr("From")
                value: page.clock(page.student.from)
                wanted: 4
                trailingColor: Look.accent
                KeyNavigation.down: to
                onStepped: by => page.study({
                        from: page.moved(page.student.from, by)
                    })
                onTyped: digits => page.typed(digits, "from")
                onClicked: stepped(1)
            }
            StepRow {
                id: to

                objectName: "to"
                width: parent.width
                u: page.u
                title: qsTr("To")
                value: page.clock(page.student.to)
                wanted: 4
                trailingColor: Look.accent
                KeyNavigation.down: days
                onStepped: by => page.study({
                        to: page.moved(page.student.to, by)
                    })
                onTyped: digits => page.typed(digits, "to")
                onClicked: stepped(1)
            }
            StepRow {
                id: days

                objectName: "days"
                width: parent.width
                u: page.u
                title: qsTr("Days")
                value: page.kinds[page.kind].name
                trailingColor: Look.accent
                onStepped: by => page.study({
                        days: page.kinds[(page.kind + by + page.kinds.length) % page.kinds.length].days
                    })
                onClicked: stepped(1)
            }
            Text {
                x: 16 * page.u
                width: parent.width - 2 * x
                topPadding: 12 * page.u
                bottomPadding: 16 * page.u
                wrapMode: Text.Wrap
                font.pixelSize: 14 * page.u
                font.family: Theme.fontFamily
                color: Look.muted
                text: qsTr("A paused app does not open, and its notifications wait silently in the Hub. Phone, Messages, Contacts, Clock and Settings always work.")
            }
        }
    }
}
