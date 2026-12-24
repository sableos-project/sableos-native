import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../CalendarLogic.js" as Logic
import "Days.js" as Days
import "ui"
import "ui/Look.js" as Look

// A new event, or one to change. Leaving saves it, as BlackBerry's editors
// did; one without a title is not kept. Left and Right change a day or a
// time, digits type a time and Enter shows the choices.
SablePage {
    id: page

    property var app
    property var original: null
    property date date: new Date()
    property int start: 12 * 60
    property int length: 60
    property bool allDay: false
    // What a new one is called to begin with.
    property string named
    property string recurring: "none"
    property int reminder: 0
    property bool dropped: false
    readonly property int end: (start + length) % 1440

    objectName: "eventForm"
    onStatusChanged: {
        if (status === PageStatus.Active)
            (original ? dayRow : titleField).forceActiveFocus();
        else if (status === PageStatus.Deactivating && pageStack.depth < depthHere)
            save();
    }
    property int depthHere: 0
    Component.onCompleted: {
        titleField.text = named;
        if (!original)
            return;
        const t = Logic.parseTime(original.time);
        titleField.text = original.title || "";
        date = Logic.parseDate(original.date);
        start = t.hour * 60 + t.minute;
        length = original.endTime ? Logic.duration(original.time, original.endTime) : 60;
        allDay = !!original.allDay;
        recurring = original.recurring || "none";
        reminder = original.reminder === undefined ? 0 : original.reminder;
        placeField.text = original.location || "";
        noteField.text = original.description || "";
    }

    function text(minutes) {
        return Logic.timeString(Math.floor(minutes / 60), minutes % 60);
    }

    function shown(minutes) {
        return Format.formatDate(new Date(2000, 0, 1, Math.floor(minutes / 60), minutes % 60), Formatter.TimeValue);
    }

    function event() {
        return Object.assign({}, original || {}, {
            title: titleField.text.trim(),
            date: Logic.dateKey(date),
            time: text(start),
            endTime: text(end),
            location: placeField.text.trim(),
            allDay: allDay,
            recurring: recurring,
            reminder: reminder,
            description: noteField.text.trim()
        });
    }

    function save() {
        if (dropped)
            return;
        const now = event();
        if (now.title === "") {
            if (now.location !== "" || now.description !== "" || original)
                Notices.show(qsTr("An event needs a title. It wasn't saved."));
            return;
        }
        if (!original || JSON.stringify(now) !== JSON.stringify(Object.assign({}, original, now, original)))
            app.saveEvent(now);
    }

    function step(minutes, by) {
        return (Math.floor(minutes / 15) * 15 + by * 15 + 1440) % 1440;
    }

    function setEnd(minutes) {
        length = ((minutes - start) % 1440 + 1440) % 1440;
    }

    function pickDate() {
        const dialog = pageStack.push("Sailfish.Silica.DatePickerDialog", {
            date: date
        });
        dialog.accepted.connect(() => page.date = dialog.date);
    }

    function pickTime(minutes, use) {
        const dialog = pageStack.push("Sailfish.Silica.TimePickerDialog", {
            hour: Math.floor(minutes / 60),
            minute: minutes % 60
        });
        dialog.accepted.connect(() => use(dialog.hour * 60 + dialog.minute));
    }

    function typeTime(digits, use) {
        const t = Days.typedTime(digits);
        if (t)
            use(t.hour * 60 + t.minute);
        else
            Notices.show(qsTr("Type a time as four digits, such as 0930"));
    }

    function choose(title, values, now, name, use) {
        menu.show(title, values.map(v => ({
                    icon: v === now ? "check" : "",
                    name: name(v),
                    act: () => use(v)
                })));
        menu.current = Math.max(0, values.indexOf(now));
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.original ? qsTr("Edit event") : qsTr("New event")
        icon: "close"
        iconName: qsTr("Leave without saving")
        icon2: "check"
        icon2Name: qsTr("Save")
        onIconClicked: {
            page.dropped = true;
            pageStack.pop();
        }
        onIcon2Clicked: pageStack.pop()
    }
    SilicaFlickable {
        id: scroll

        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: form.height
        clip: true

        // The focused row stays in view.
        function show(item) {
            if (item.y < contentY)
                contentY = item.y;
            else if (item.y + item.height > contentY + height)
                contentY = item.y + item.height - height;
        }

        Column {
            id: form

            width: parent.width

            Field {
                id: titleField

                objectName: "title"
                width: parent.width
                u: page.u
                label: qsTr("What")
                hint: qsTr("Lunch with Sam")
                KeyNavigation.down: dayRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onEntered: dayRow.forceActiveFocus()
            }
            StepRow {
                id: dayRow

                objectName: "day"
                width: parent.width
                u: page.u
                title: qsTr("Day")
                value: Qt.locale().standaloneDayName(page.date.getDay(), Locale.ShortFormat) + ", " + Days.dayText(page.date) + ", " + page.date.getFullYear()
                trailingColor: Look.accent
                KeyNavigation.up: titleField
                KeyNavigation.down: allDayRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onStepped: by => page.date = Days.plus(page.date, by)
                onClicked: page.pickDate()
            }
            ToggleRow {
                id: allDayRow

                objectName: "allDay"
                width: parent.width
                contentHeight: 48 * page.u
                u: page.u
                title: qsTr("All day")
                on: page.allDay
                KeyNavigation.up: dayRow
                KeyNavigation.down: startRow.visible ? startRow : repeatRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onToggled: on => page.allDay = on
            }
            StepRow {
                id: startRow

                objectName: "start"
                width: parent.width
                u: page.u
                visible: !page.allDay
                title: qsTr("From")
                value: page.shown(page.start)
                wanted: 4
                trailingColor: Look.accent
                KeyNavigation.up: allDayRow
                KeyNavigation.down: endRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onStepped: by => page.start = page.step(page.start, by)
                onTyped: digits => page.typeTime(digits, m => page.start = m)
                onClicked: page.pickTime(page.start, m => page.start = m)
            }
            StepRow {
                id: endRow

                objectName: "end"
                width: parent.width
                u: page.u
                visible: !page.allDay
                title: page.end < page.start ? qsTr("To, the next day") : qsTr("To")
                value: page.shown(page.end)
                wanted: 4
                trailingColor: Look.accent
                KeyNavigation.up: startRow
                KeyNavigation.down: placeField
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onStepped: by => page.setEnd(page.step(page.end, by))
                onTyped: digits => page.typeTime(digits, page.setEnd)
                onClicked: page.pickTime(page.end, page.setEnd)
            }
            Field {
                id: placeField

                objectName: "place"
                width: parent.width
                u: page.u
                label: qsTr("Where")
                KeyNavigation.up: endRow.visible ? endRow : allDayRow
                KeyNavigation.down: repeatRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onEntered: repeatRow.forceActiveFocus()
            }
            StepRow {
                id: repeatRow

                objectName: "repeat"
                width: parent.width
                u: page.u
                title: qsTr("Repeats")
                value: page.app.repeatText(page.recurring)
                trailingColor: page.recurring === "none" ? Look.muted : Look.accent
                KeyNavigation.up: placeField
                KeyNavigation.down: reminderRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onStepped: by => page.recurring = Logic.repeatModes[Math.max(0, Math.min(Logic.repeatModes.length - 1, Logic.repeatModes.indexOf(page.recurring) + by))]
                onClicked: page.choose(qsTr("Repeats"), Logic.repeatModes, page.recurring, page.app.repeatText, v => page.recurring = v)
            }
            StepRow {
                id: reminderRow

                objectName: "reminder"
                width: parent.width
                u: page.u
                title: qsTr("Remind me")
                value: page.app.reminderText(page.reminder)
                trailingColor: page.reminder < 0 ? Look.muted : Look.accent
                KeyNavigation.up: repeatRow
                KeyNavigation.down: noteField
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onStepped: by => page.reminder = Logic.reminderMinutes[Math.max(0, Math.min(Logic.reminderMinutes.length - 1, Logic.reminderMinutes.indexOf(page.reminder) + by))]
                onClicked: page.choose(qsTr("Remind me"), Logic.reminderMinutes, page.reminder, page.app.reminderText, v => page.reminder = v)
            }
            Field {
                id: noteField

                objectName: "note"
                width: parent.width
                u: page.u
                label: qsTr("Note")
                KeyNavigation.up: reminderRow
                onActiveFocusChanged: if (activeFocus)
                    scroll.show(this)
                onEntered: pageStack.pop()
            }
        }
    }
}
