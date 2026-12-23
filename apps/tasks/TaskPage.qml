import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Agenda.js" as Agenda
import "sable/ui"
import "sable/ui/Look.js" as Look

// One task. Leaving saves it, as BlackBerry's editors did; one without a
// title is not kept.
SablePage {
    id: page

    property var app
    property var task: Agenda.blank()
    property string due: task.due || ""
    property string time: task.time ? task.time.slice(0, 5) : ""
    property string repeat: task.repeat || "none"
    property bool important: task.important === true
    property bool gone: false

    objectName: "taskPage"
    onStatusChanged: {
        if (status === PageStatus.Active && !gone)
            if (title.text === "")
                title.forceActiveFocus();
            else
                dueRow.forceActiveFocus();
        else if (status === PageStatus.Deactivating && pageStack.depth < 2)
            save();
    }

    function save() {
        if (gone || title.text.trim() === "")
            return;
        const now = Object.assign({}, task, {
            title: title.text.trim(),
            note: note.text.trim(),
            due: due || null,
            time: due && time ? time : null,
            repeat: due ? repeat : "none",
            important: important
        });
        const before = Object.assign({}, task, {
            time: task.time ? task.time.slice(0, 5) : null
        });
        if (JSON.stringify(now) !== JSON.stringify(before))
            app.save(now);
    }

    function pickDue() {
        const on = days => () => page.due = Agenda.iso(Agenda.plus(new Date(), days));
        menu.show(qsTr("Due"), [
            {
                icon: "today",
                name: qsTr("Today"),
                act: on(0)
            },
            {
                icon: "next",
                name: qsTr("Tomorrow"),
                act: on(1)
            },
            {
                icon: "calendar",
                name: qsTr("In a week"),
                act: on(7)
            },
            {
                icon: "calendar",
                name: qsTr("Another day"),
                act: pickDate
            },
            due === "" ? null : {
                icon: "close",
                name: qsTr("Any time"),
                act: () => page.due = ""
            }]);
    }

    function pickDate() {
        const dialog = pageStack.push("Sailfish.Silica.DatePickerDialog", {
            date: due ? Agenda.day(due) : new Date()
        });
        dialog.accepted.connect(() => page.due = Agenda.iso(dialog.date));
    }

    function pickTime() {
        const now = (time || "09:00").split(":").map(Number);
        const dialog = pageStack.push("Sailfish.Silica.TimePickerDialog", {
            hour: now[0],
            minute: now[1]
        });
        dialog.accepted.connect(() => {
            page.time = Agenda.pad(dialog.hour) + ":" + Agenda.pad(dialog.minute);
            if (page.due === "")
                page.due = Agenda.iso(new Date());
        });
    }

    keyed: event => {
        if (title.activeFocus || note.activeFocus)
            return false;
        switch (event.key) {
        case Qt.Key_I:
            important = !important;
            return true;
        case Qt.Key_D:
            remove();
            return true;
        }
        return false;
    }

    function remove() {
        gone = true;
        if (task.id)
            app.remove(task);
        pageStack.pop();
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.task.id ? qsTr("Task") : qsTr("New task")
        icon: page.task.id ? "delete" : ""
        iconName: qsTr("Delete")
        onIconClicked: page.remove()
    }
    SilicaFlickable {
        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: form.height
        clip: true

        Column {
            id: form

            width: parent.width

            Field {
                id: title

                objectName: "title"
                width: parent.width
                u: page.u
                label: qsTr("What")
                hint: qsTr("What there is to do")
                text: page.task.title
                KeyNavigation.down: dueRow
                onEntered: pageStack.pop()
            }
            ListRow {
                id: dueRow

                objectName: "due"
                width: parent.width
                contentHeight: 48 * page.u
                u: page.u
                title: qsTr("Due")
                trailing: page.due ? Agenda.dateText(page.due, page.app.today) : qsTr("Any time")
                trailingColor: page.due ? Look.accent : Look.muted
                KeyNavigation.up: title
                KeyNavigation.down: timeRow
                onClicked: page.pickDue()
            }
            ListRow {
                id: timeRow

                objectName: "time"
                width: parent.width
                contentHeight: 48 * page.u
                u: page.u
                title: qsTr("Remind me at")
                trailing: page.due && page.time ? Agenda.timeText(page.time) : qsTr("No reminder")
                trailingColor: page.due && page.time ? Look.accent : Look.muted
                KeyNavigation.up: dueRow
                KeyNavigation.down: repeatRow
                onClicked: page.time === "" ? page.pickTime() : page.menu.show(qsTr("Remind me at"), [
                    {
                        icon: "clock",
                        name: qsTr("Another time"),
                        act: () => page.pickTime()
                    },
                    {
                        icon: "close",
                        name: qsTr("No reminder"),
                        act: () => page.time = ""
                    }
                ])
            }
            ListRow {
                id: repeatRow

                objectName: "repeat"
                width: parent.width
                contentHeight: 48 * page.u
                u: page.u
                enabled: page.due !== ""
                opacity: enabled ? 1 : 0.4
                title: qsTr("Repeats")
                trailing: Agenda.repeatText(page.due ? page.repeat : "none")
                trailingColor: page.due && page.repeat !== "none" ? Look.accent : Look.muted
                KeyNavigation.up: timeRow
                KeyNavigation.down: importantRow
                onClicked: page.menu.show(qsTr("Repeats"), Agenda.REPEATS.map(r => ({
                            icon: r[0] === page.repeat ? "check" : r[0] === "none" ? "close" : "repeat",
                            name: r[1],
                            act: () => page.repeat = r[0]
                        })))
            }
            ToggleRow {
                id: importantRow

                objectName: "important"
                width: parent.width
                contentHeight: 48 * page.u
                u: page.u
                title: qsTr("Important")
                on: page.important
                KeyNavigation.up: repeatRow
                KeyNavigation.down: note
                onToggled: on => page.important = on
            }
            Field {
                id: note

                objectName: "note"
                width: parent.width
                u: page.u
                label: qsTr("Note")
                text: page.task.note
                KeyNavigation.up: importantRow
                onEntered: pageStack.pop()
            }
        }
    }
}
