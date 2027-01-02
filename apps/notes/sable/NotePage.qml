pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Keel.Actions 1.0
import Sailfish.Share 1.0
import "../NotesStore.js" as Store
import "Lines.js" as Lines
import "ui"
import "ui/Look.js" as Look

// A note, written straight onto the page and kept as it is typed. Its first
// line is its title. Ctrl with T makes the line a task or ticks it, with L
// puts a bullet before it, with Z and Y undoes and redoes.
SablePage {
    id: page

    property var store
    property int noteId: -1
    // For a new one: the folder it goes into and what it starts with.
    property string folder
    property string start
    // A start someone typed is worth keeping as it is.
    property bool keepsStart: false
    property bool discarded: false
    readonly property var note: store.notes.find(n => n.id === noteId)
    readonly property alias editor: body
    property string _loaded

    objectName: "notePage"

    function commit() {
        autosave.stop();
        if (discarded || (body.text === _loaded && (note || !keepsStart)))
            return;
        const text = Lines.stored(body.text);
        if (Store.titleOf(text) === "" || (!note && !keepsStart && body.text.trim() === start.trim()))
            return;
        if (!note) {
            let next = Store.create(store.notes, text, Date.now(), store.nextId);
            const id = next[0].id;
            if (folder !== "")
                next = Store.edit(next, id, {
                    tag: folder
                });
            if (!store.save(next))
                return;
            noteId = id;
        } else if (!store.save(Store.update(store.notes, noteId, text, Date.now()))) {
            return;
        }
        _loaded = body.text;
    }

    // A note emptied and left is deleted, not kept as an empty "Untitled".
    function leave() {
        if (note && body.text.trim() === "" && !discarded) {
            discarded = true;
            autosave.stop();
            store.save(Store.remove(store.notes, noteId));
            return;
        }
        commit();
    }

    // TextEdit updates its length and rendered layout during a replacement.
    // Do not hand QTextCursor a position from the previous document.
    function boundedPosition(position) {
        return Math.max(0, Math.min(position, body.length, body.text.length));
    }

    // The text from `from` to `to` replaced, as one step to undo.
    function put(from, to, text) {
        const first = boundedPosition(from);
        const last = Math.max(first, boundedPosition(to));
        const at = body.cursorPosition;
        body.remove(first, last);
        body.insert(first, text);
        body.cursorPosition = boundedPosition(at < first ? at : Math.max(first, at + text.length - (last - first)));
    }

    function tick(at) {
        if (at < 0 || at >= Math.min(body.length, body.text.length))
            return;
        const mark = body.text[at];
        if (mark !== Lines.EMPTY && mark !== Lines.TICKED)
            return;
        put(at, at + 1, mark === Lines.EMPTY ? Lines.TICKED : Lines.EMPTY);
    }

    // The line's mark: a task becomes ticked and back, anything else a task.
    function markTask() {
        const line = Lines.lineAt(body.text, body.cursorPosition);
        const s = Lines.startOf(line.text);
        if (s.mark === "task" || s.mark === "ticked")
            tick(line.start + s.indent.length);
        else
            put(line.start + s.indent.length, line.start + Math.max(s.indent.length, s.length), Lines.EMPTY + " ");
        body.forceActiveFocus();
    }

    function markBullet() {
        const line = Lines.lineAt(body.text, body.cursorPosition);
        const s = Lines.startOf(line.text);
        put(line.start + s.indent.length, line.start + Math.max(s.indent.length, s.length), s.mark === "bullet" ? "" : "\u2022 ");
        body.forceActiveFocus();
    }

    // Enter in a list goes on with it, and on an empty line of one ends it.
    function newLine() {
        if (body.selectedText !== "")
            return false;
        const line = Lines.lineAt(body.text, body.cursorPosition);
        const s = Lines.startOf(line.text);
        if (s.mark === "" || body.cursorPosition < line.start + s.length)
            return false;
        if (line.text.length === s.length) {
            body.remove(line.start, line.start + s.length);
            return true;
        }
        body.insert(body.cursorPosition, "\n" + s.indent + (s.mark === "bullet" ? line.text[s.indent.length] : Lines.EMPTY) + " ");
        return true;
    }

    function remove() {
        if (!note)
            return pageStack.pop();
        remorse.execute(qsTr("Deleting note"), () => {
            page.discarded = true;
            page.store.save(Store.remove(page.store.notes, page.noteId));
            pageStack.pop();
        });
    }

    function sendTo() {
        commit();
        sharing.resources = [
            {
                name: Lines.plainTitle(Lines.shown(Store.titleOf(body.text))),
                data: body.text,
                type: "text/plain"
            }
        ];
        sharing.trigger();
    }

    function mainMenu() {
        commit();
        menu.show("", [
            {
                icon: "ticked",
                name: qsTr("Task, or done"),
                key: qsTr("Ctrl T"),
                act: markTask
            },
            {
                icon: "list",
                name: qsTr("Bullet"),
                key: qsTr("Ctrl L"),
                act: markBullet
            },
            body.canUndo ? {
                icon: "undo",
                name: qsTr("Undo"),
                key: qsTr("Ctrl Z"),
                act: () => body.undo()
            } : null, body.canRedo ? {
                icon: "redo",
                name: qsTr("Redo"),
                key: qsTr("Ctrl Y"),
                act: () => body.redo()
            } : null, note ? {
                icon: note.pinned ? "unpin" : "pin",
                name: note.pinned ? qsTr("Unpin") : qsTr("Pin to the top"),
                act: () => store.save(Store.setPinned(store.notes, noteId, !note.pinned))
            } : null, note ? {
                icon: "folder",
                name: qsTr("Move to a folder"),
                act: () => store.moveNote(noteId, menu)
            } : null, body.text.trim() !== "" ? {
                icon: "share",
                name: qsTr("Share"),
                act: sendTo
            } : null,
            {
                icon: "delete",
                name: qsTr("Delete"),
                act: remove
            }
        ]);
    }

    keyed: event => {
        if (event.key === Qt.Key_Menu && event.modifiers === Qt.NoModifier) {
            if (!event.isAutoRepeat && !page.menu.open)
                mainMenu();
            return true;
        }
        return false;
    }

    onStatusChanged: {
        if (status === PageStatus.Deactivating)
            leave();
        else if (status === PageStatus.Active)
            body.forceActiveFocus();
    }
    // Loaded once: following the saved note would rewrite the text mid-typing.
    Component.onCompleted: {
        body.text = note ? Lines.shown(Store.text(note)) : start;
        _loaded = body.text;
        body.cursorPosition = body.length;
        autosave.stop();
    }

    KeelContext {
        purpose: "editing a note"
        text: body.text
        active: page.status === PageStatus.Active
    }
    ShareAction {
        id: sharing

        mimeType: "text/plain"
    }
    Timer {
        id: autosave

        interval: 800
        onTriggered: page.commit()
    }
    RemorsePopup {
        id: remorse
    }
    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: !page.note ? qsTr("New note") : page.note.tag || qsTr("Note")
        note: page.note ? Store.when(page.note.timestamp, new Date()) : ""
    }
    SilicaFlickable {
        id: sheet

        anchors {
            top: heading.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        contentHeight: body.height

        function follow(y, h) {
            if (y < contentY)
                contentY = Math.max(0, y - body.topPadding);
            else if (y + h > contentY + height)
                contentY = y + h - height + 8 * page.u;
        }

        TextEdit {
            id: body

            objectName: "body"
            x: 16 * page.u
            width: sheet.width - 2 * x
            height: Math.max(implicitHeight, sheet.height)
            topPadding: 12 * page.u
            bottomPadding: 16 * page.u
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            color: Look.ink
            selectionColor: Look.accent
            font.family: Theme.fontFamily
            font.pixelSize: 18 * page.u
            onTextChanged: autosave.restart()
            onCursorRectangleChanged: sheet.follow(cursorRectangle.y, cursorRectangle.height)
            Keys.onPressed: event => {
                // This is a deliberate editor-local Menu action, not a
                // page shortcut or a printable key. Keep the shared editor
                // guard intact for ordinary keys and modified Menu presses.
                if (event.key === Qt.Key_Menu && event.modifiers === Qt.NoModifier) {
                    event.accepted = true;
                    if (!event.isAutoRepeat && !page.menu.open)
                        page.mainMenu();
                    return;
                }
                const ctrl = event.modifiers & Qt.ControlModifier;
                if (ctrl && event.key === Qt.Key_T)
                    page.markTask();
                else if (ctrl && event.key === Qt.Key_L)
                    page.markBullet();
                else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                    event.accepted = page.newLine();
                else
                    event.accepted = false;
                if (ctrl && (event.key === Qt.Key_T || event.key === Qt.Key_L))
                    event.accepted = true;
            }

            Text {
                y: body.topPadding
                visible: body.text === "" && !body.preeditText
                text: qsTr("Write a note")
                color: Look.outline
                font: body.font
            }
            // The boxes are drawn: not every font has them.
            Repeater {
                model: Lines.boxes(body.text)

                Rectangle {
                    id: box

                    required property var modelData
                    // Delegates from the old text may briefly coexist with
                    // the new document while a task mark is replaced.
                    readonly property bool validMark: modelData.at >= 0 && modelData.at < Math.min(body.length, body.text.length) && (body.text[modelData.at] === Lines.EMPTY || body.text[modelData.at] === Lines.TICKED)
                    readonly property rect from: {
                        body.contentHeight;
                        body.width;
                        return box.validMark ? body.positionToRectangle(page.boundedPosition(box.modelData.at)) : Qt.rect(0, 0, 0, 0);
                    }
                    readonly property rect to: {
                        body.contentHeight;
                        body.width;
                        return box.validMark ? body.positionToRectangle(page.boundedPosition(box.modelData.at + 1)) : Qt.rect(0, 0, 0, 0);
                    }

                    objectName: "box"
                    visible: validMark
                    x: from.x
                    y: from.y
                    width: Math.max(1, to.x - from.x)
                    height: from.height
                    color: Look.black

                    SableIcon {
                        anchors.centerIn: parent
                        size: 20 * page.u
                        name: box.modelData.ticked ? "ticked" : "unticked"
                        color: box.modelData.ticked ? Look.muted : Look.accent
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -10 * page.u
                        onClicked: page.tick(box.modelData.at)
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "task",
                icon: "ticked",
                name: qsTr("Task")
            },
            {
                id: "bullet",
                icon: "list",
                name: qsTr("Bullet")
            },
            {
                id: "share",
                icon: "share",
                name: qsTr("Share"),
                off: body.text.trim() === ""
            },
            {
                id: "delete",
                icon: "delete",
                name: qsTr("Delete")
            },
            {
                id: "more",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            switch (id) {
            case "task":
                return page.markTask();
            case "bullet":
                return page.markBullet();
            case "share":
                return page.sendTo();
            case "delete":
                return page.remove();
            default:
                page.mainMenu();
            }
        }
    }
}
