pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Agenda.js" as Agenda
import "sable/ui"
import "sable/ui/Look.js" as Look

// The list by day. Typing writes a new task, Space ticks one, Enter opens
// it, D takes it away; Left and Right change to the ticked ones and back.
SablePage {
    id: page

    property var app
    property bool done: false
    readonly property var rows: Agenda.rows(app.tasks, app.today, done)
    // The task the list was on, found again after a change.
    property int at: 0
    property bool inList: false

    objectName: "tasksPage"
    // Back from a task, on the row it was opened from.
    onStatusChanged: if (status === PageStatus.Active)
        settle()
    onRowsChanged: Qt.callLater(settle)

    function settle() {
        if (!inList)
            return;
        if (list.count === 0) {
            inList = false;
            return page.forceActiveFocus();
        }
        focusRow(Math.min(at, list.count - 1));
    }

    function focusRow(index) {
        inList = true;
        list.currentIndex = index;
        list.forceActiveFocus();
        list.positionViewAtIndex(index, ListView.Contain);
        list.currentItem.forceActiveFocus();
    }

    function show(id) {
        inList = false;
        done = id === "done";
        at = 0;
        list.currentIndex = -1;
        page.forceActiveFocus();
    }

    function open(task) {
        pageStack.push(Qt.resolvedUrl("TaskPage.qml"), {
            app: app,
            task: task
        });
    }

    // Starts a new task with `text`, from another page of the list too.
    function write(text) {
        if (done)
            show("");
        entry.clear();
        entry.start(text);
    }

    function add() {
        if (entry.text.trim() !== "")
            app.save(Agenda.typed(entry.text, new Date()));
        entry.clear();
        page.forceActiveFocus();
    }

    function actions(task) {
        return [
            {
                icon: task.done ? "unticked" : "ticked",
                name: task.done ? qsTr("Not done") : qsTr("Done"),
                act: () => app.tick(task)
            },
            {
                icon: "edit",
                name: qsTr("Edit"),
                act: () => open(task)
            },
            task.done ? null : {
                icon: "today",
                name: qsTr("Move to today"),
                act: () => app.save(Object.assign({}, task, {
                        due: Agenda.iso(app.today)
                    }))
            }, task.done ? null : {
                icon: "next",
                name: qsTr("Move to tomorrow"),
                act: () => app.save(Object.assign({}, task, {
                        due: Agenda.iso(Agenda.plus(app.today, 1))
                    }))
            },
            {
                icon: "delete",
                name: qsTr("Delete"),
                act: () => app.remove(task)
            }
        ];
    }

    keyed: event => {
        const task = list.activeFocus && rows[list.currentIndex] ? rows[list.currentIndex].task : null;
        if (task)
            at = list.currentIndex;
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            show(done ? "open" : "done");
            return true;
        case Qt.Key_Down:
            if (list.activeFocus || list.count === 0)
                return false;
            focusRow(Math.max(0, list.currentIndex));
            return true;
        case Qt.Key_Menu:
            if (task)
                menu.show(task.title, actions(task));
            else
                menu.show("", [
                    {
                        icon: "add",
                        name: qsTr("New task"),
                        act: () => open(Agenda.blank())
                    },
                    {
                        icon: "delete",
                        name: qsTr("Clear the ticked ones"),
                        act: () => app.clearDone()
                    }
                ]);
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (task) {
                app.remove(task);
                return true;
            }
        }
        if (event.key === Qt.Key_N && event.modifiers & Qt.ControlModifier) {
            open(Agenda.blank());
            return true;
        }
        if (!event.isAutoRepeat && !(event.modifiers & Qt.ControlModifier) && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            entry.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.done ? qsTr("Done") : qsTr("Tasks")
        note: page.app.problem !== "" ? page.app.problem : page.app.today.toLocaleDateString(Qt.locale(), "dddd d MMMM")
    }
    Rectangle {
        id: entry

        property alias text: field.text

        function start(text) {
            page.inList = false;
            field.forceActiveFocus();
            field.text += text;
        }
        function clear() {
            field.text = "";
            field.focus = false;
        }

        anchors.top: title.bottom
        width: parent.width
        height: page.done ? 0 : 44 * page.u
        visible: !page.done
        color: Look.raised

        SableIcon {
            x: 16 * page.u
            anchors.verticalCenter: parent.verticalCenter
            name: "add"
            size: 20 * page.u
            color: field.activeFocus ? Look.accent : Look.muted
        }
        TextInput {
            id: field

            objectName: "entry"
            anchors {
                left: parent.left
                leftMargin: 48 * page.u
                right: parent.right
                rightMargin: 16 * page.u
                verticalCenter: parent.verticalCenter
            }
            color: Look.ink
            selectionColor: Look.accent
            clip: true
            font.family: Theme.fontFamily
            font.pixelSize: 17 * page.u
            Accessible.role: Accessible.EditableText
            Accessible.name: qsTr("New task")
            Keys.onPressed: event => {
                switch (event.key) {
                case Qt.Key_Return:
                case Qt.Key_Enter:
                    page.add();
                    break;
                case Qt.Key_Escape:
                case Qt.Key_Back:
                    entry.clear();
                    page.forceActiveFocus();
                    break;
                case Qt.Key_Down:
                    page.forceActiveFocus();
                    if (list.count > 0)
                        page.focusRow(0);
                    break;
                default:
                    return;
                }
                event.accepted = true;
            }

            Text {
                visible: field.text === "" && !field.preeditText
                text: qsTr("Type a task, such as Call mum tomorrow 6pm")
                color: Look.muted
                font.family: field.font.family
                font.pixelSize: 15 * page.u
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        MouseArea {
            anchors.fill: parent
            visible: !field.activeFocus
            onClicked: field.forceActiveFocus()
        }
    }
    Item {
        anchors {
            top: entry.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "tasks"
            anchors.fill: parent
            model: page.rows
            currentIndex: -1
            section.property: "section"
            section.delegate: ListHeading {
                required property string section

                u: page.u
                text: section
            }
            delegate: ListRow {
                id: row

                required property var modelData
                required property int index
                readonly property var task: modelData.task

                objectName: "taskRow"
                width: list.width
                contentHeight: 50 * page.u
                u: page.u
                lead: 56
                title: task.title
                strong: task.important
                detail: Agenda.detail(task, page.app.today)
                detailColor: !task.done && modelData.section === qsTr("Overdue") ? Look.alert : Look.muted
                trailing: task.important ? "!" : ""
                trailingColor: Look.accent
                opacity: task.done ? 0.65 : 1
                onClicked: {
                    page.inList = true;
                    page.at = index;
                    page.open(task);
                }
                // A row takes Space as a click.
                Keys.onSpacePressed: event => {
                    if (event.isAutoRepeat)
                        return;
                    page.at = index;
                    page.app.tick(task);
                }
                onMenuRequested: page.menu.show(task.title, page.actions(task))

                MouseArea {
                    objectName: "tick"
                    width: 52 * page.u
                    height: row.contentHeight
                    onClicked: page.app.tick(row.task)
                    Accessible.role: Accessible.CheckBox
                    Accessible.name: qsTr("Done")
                    Accessible.checked: !!row.task.done

                    SableIcon {
                        x: 16 * page.u
                        anchors.verticalCenter: parent.verticalCenter
                        name: row.task.done ? "ticked" : "unticked"
                        size: 26 * page.u
                        color: row.task.done ? Look.accent : Look.muted
                    }
                }
            }
        }
        EmptyNote {
            u: page.u
            visible: page.app.loaded && list.count === 0
            title: page.done ? qsTr("Nothing ticked yet") : qsTr("Nothing to do")
            text: page.done ? "" : qsTr("Start typing to add a task. A day or a time at the end sets when it is due.")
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
                id: "open",
                icon: "tasks",
                name: qsTr("To do"),
                on: !page.done,
                count: page.app.dueNow
            },
            {
                id: "new",
                icon: "add",
                name: qsTr("New task"),
                main: true
            },
            {
                id: "done",
                icon: "done",
                name: qsTr("Done"),
                on: page.done
            }
        ]
        onPicked: id => id === "new" ? page.open(Agenda.blank()) : page.show(id)
    }
}
