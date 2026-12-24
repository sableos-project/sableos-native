pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../ClockLogic.js" as Logic
import "Typed.js" as Typed
import "ui"
import "ui/Look.js" as Look

// An alarm. Its time is typed as four digits or stepped by Left and Right,
// with A and P for before and after noon; leaving saves it, but not a new
// one that was only looked at.
SablePage {
    id: page

    property var app
    property string alarmId: ""
    property int hour
    property int minute
    property alias label: nameField.text
    property var repeat: []
    property bool dropped: false
    property bool ready: false
    property string before

    objectName: "alarmForm"

    readonly property string timeText: Format.formatDate(new Date(2000, 0, 1, hour, minute), Formatter.TimeValue)
    readonly property var kinds: [
        {
            name: qsTr("Once"),
            days: []
        },
        {
            name: qsTr("Every day"),
            days: [0, 1, 2, 3, 4, 5, 6]
        },
        {
            name: qsTr("Weekdays"),
            days: [1, 2, 3, 4, 5]
        },
        {
            name: qsTr("Weekends"),
            days: [0, 6]
        }
    ]
    readonly property int kind: kinds.findIndex(k => k.days.join() === repeat.slice().sort().join())

    function state() {
        return JSON.stringify([hour, minute, label.trim(), repeat.slice().sort()]);
    }

    function set(minutes) {
        const m = (minutes % 1440 + 1440) % 1440;
        hour = Math.floor(m / 60);
        minute = m % 60;
        ready = true;
    }

    function save() {
        if (dropped || (alarmId !== "" ? state() === before : !ready && state() === before))
            return;
        app.saveAlarm(alarmId, hour, minute, label.trim(), repeat);
    }

    function done() {
        ready = true;
        pageStack.pop();
    }

    function typed(digits) {
        const t = Typed.time(digits);
        if (t)
            set(t.hour * 60 + t.minute);
        else
            Notices.show(qsTr("Type a time as four digits, such as 0645"));
    }

    function pickTime() {
        const dialog = pageStack.push("Sailfish.Silica.TimePickerDialog", {
            hour: hour,
            minute: minute
        });
        dialog.accepted.connect(() => page.set(dialog.hour * 60 + dialog.minute));
    }

    keyed: event => {
        if (event.isAutoRepeat || !timeRow.activeFocus)
            return false;
        switch (event.key) {
        case Qt.Key_A:
            set(hour % 12 * 60 + minute);
            return true;
        case Qt.Key_P:
            set((hour % 12 + 12) * 60 + minute);
            return true;
        }
        return false;
    }

    onStatusChanged: {
        if (status === PageStatus.Active && !page.activeFocusOnRow())
            timeRow.forceActiveFocus();
        else if (status === PageStatus.Deactivating && pageStack.currentPage !== page && !_child())
            save();
    }
    Component.onCompleted: before = state()

    function activeFocusOnRow() {
        return timeRow.activeFocus || nameField.activeFocus || repeatRow.activeFocus || days.activeFocus;
    }

    // Under a page of its own, such as the time picker.
    function _child() {
        return pageStack.previousPage(pageStack.currentPage) === page;
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.alarmId ? qsTr("Edit alarm") : qsTr("New alarm")
        icon: "close"
        iconName: qsTr("Leave without saving")
        icon2: "check"
        icon2Name: qsTr("Save")
        onIconClicked: {
            page.dropped = true;
            pageStack.pop();
        }
        onIcon2Clicked: page.done()
    }
    Column {
        anchors.top: heading.bottom
        width: parent.width

        StepRow {
            id: timeRow

            objectName: "time"
            width: parent.width
            contentHeight: 58 * u
            u: page.u
            title: qsTr("Rings at")
            value: page.timeText
            wanted: 4
            trailingColor: Look.accent
            KeyNavigation.down: repeatRow
            onStepped: by => page.set(Math.floor((page.hour * 60 + page.minute) / 5) * 5 + (by > 0 ? 5 : page.minute % 5 ? 0 : -5))
            onTyped: digits => page.typed(digits)
            onClicked: page.pickTime()
        }
        StepRow {
            id: repeatRow

            objectName: "repeat"
            width: parent.width
            u: page.u
            title: qsTr("Repeats")
            value: page.kind >= 0 ? page.kinds[page.kind].name : Logic.repeatSummary(page.repeat, d => Qt.locale().dayName(d, Locale.ShortFormat))
            trailingColor: page.repeat.length ? Look.accent : Look.muted
            KeyNavigation.up: timeRow
            KeyNavigation.down: days
            onStepped: by => page.repeat = page.kinds[(page.kind + by + page.kinds.length + (page.kind < 0 && by < 0 ? 1 : 0)) % page.kinds.length].days
            onClicked: stepped(1)
        }
        FocusScope {
            id: days

            property int current: 0
            readonly property var order: [0, 1, 2, 3, 4, 5, 6].map(d => (d + Qt.locale().firstDayOfWeek) % 7)

            objectName: "days"
            width: parent.width
            height: 52 * page.u
            activeFocusOnTab: true
            KeyNavigation.up: repeatRow
            KeyNavigation.down: nameField
            Keys.onPressed: event => {
                switch (event.key) {
                case Qt.Key_Left:
                    current = Math.max(0, current - 1);
                    break;
                case Qt.Key_Right:
                    current = Math.min(6, current + 1);
                    break;
                case Qt.Key_Space:
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Select:
                    page.repeat = Logic.toggleDay(page.repeat, order[current]);
                    break;
                default:
                    return;
                }
                event.accepted = true;
            }

            Row {
                x: 9 * page.u

                Repeater {
                    model: days.order

                    MouseArea {
                        id: day

                        required property int modelData
                        required property int index
                        readonly property bool on: page.repeat.indexOf(modelData) >= 0

                        objectName: "day"
                        width: (days.width - 18 * page.u) / 7
                        height: days.height
                        onClicked: {
                            days.current = index;
                            days.forceActiveFocus();
                            page.repeat = Logic.toggleDay(page.repeat, modelData);
                        }
                        Accessible.role: Accessible.CheckBox
                        Accessible.checkable: true
                        Accessible.checked: on
                        Accessible.name: Qt.locale().dayName(modelData, Locale.LongFormat)

                        Rectangle {
                            anchors.centerIn: parent
                            width: 46 * page.u
                            height: 34 * page.u
                            radius: 4 * page.u
                            color: day.on ? Look.accent : Look.black
                            border.width: days.activeFocus && days.current === day.index ? 2 * page.u : 1
                            border.color: days.activeFocus && days.current === day.index ? Look.ink : Look.outline

                            Text {
                                anchors.centerIn: parent
                                text: Qt.locale().dayName(day.modelData, Locale.ShortFormat)
                                color: day.on ? Look.black : Look.ink
                                font.family: Theme.fontFamily
                                font.pixelSize: 14 * page.u
                            }
                        }
                    }
                }
            }
        }
        Field {
            id: nameField

            objectName: "name"
            width: parent.width
            u: page.u
            label: qsTr("Name")
            hint: qsTr("Alarm")
            KeyNavigation.up: days
            onEntered: page.done()
        }
    }
}
