import QtQuick
import QtTest
import Sailfish.Silica 1.0
import "../NotesStore.js" as Store
import "../sable/Lines.js" as Lines
import ".."

// SableOS's notes on the Q25's screen.
TestCase {
    id: testCase

    name: "SableNotes"
    when: windowShown
    visible: true
    width: 720
    height: 650

    property var app
    property var page
    // A folder for pictures; none unless asked for.
    property string shots

    Component {
        id: value
        QtObject {
            property var value
        }
    }
    Component {
        id: appComponent
        NotesApp {
            width: 720
            height: 650
        }
    }

    readonly property var sample: [
        {
            id: 1,
            title: "Release checklist",
            content: "Release checklist\n- [x] Tests\n- [ ] Notes\n- [ ] Tag it",
            timestamp: 5000
        },
        {
            id: 2,
            title: "Packing for Leeds",
            content: "Packing for Leeds\nCharger, tickets, gift",
            timestamp: 4000,
            tag: "Travel"
        },
        {
            id: 3,
            title: "Book club list",
            content: "Book club list\nJanuary to April #Reading",
            timestamp: 3000
        }
    ]

    function open(notes, route) {
        app = createTemporaryObject(appComponent, testCase, {
            store: value.createObject(testCase, {
                value: Store.encode(notes, 10)
            }),
            imported: value.createObject(testCase, {
                value: true
            }),
            sortSetting: value.createObject(testCase, {
                value: "date"
            }),
            route: route || ""
        });
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        page = app.pageStack.currentPage;
        const list = findChild(page, "notesList");
        tryVerify(() => list.count === 0 || (list.currentItem && list.currentItem.activeFocus));
        return list;
    }

    function pushed(depth) {
        tryCompare(app.pageStack, "depth", depth);
        tryVerify(() => !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function shot(name) {
        if (shots === "")
            return;
        wait(150);
        grabImage(app).save(shots + "/notes-" + name + ".png");
    }

    function type(text) {
        for (const c of text)
            keyClick(c);
    }

    function test_lines() {
        const kept = "Shop\n- [ ] milk\n  - [x] bread\nplain - [ ] not a task\n- bullet";
        compare(Lines.shown(kept), "Shop\n\u2610 milk\n  \u2611 bread\nplain - [ ] not a task\n- bullet");
        compare(Lines.stored(Lines.shown(kept)), kept);
        compare(Lines.boxes(Lines.shown(kept)), [
            {
                at: 5,
                ticked: false
            },
            {
                at: 14,
                ticked: true
            }
        ]);
        compare(Lines.left(kept), "Tasks, 1 of 2 left");
        compare(Lines.left("Nothing"), "");
        compare(Lines.preview("A\n\n\u2610 milk\n\u2022 bread"), "milk bread");
        compare(Lines.plainTitle("\u2610 milk"), "milk");
    }

    function test_list() {
        const list = open(sample);
        compare(list.count, 3);
        compare(list.currentItem.title, "Release checklist");
        compare(list.currentItem.detail, "Tasks, 2 of 3 left");
        shot("list");
        keyClick(Qt.Key_Down);
        compare(list.currentItem.detail, "Charger, tickets, gift");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_P);
        compare(app.notes.find(n => n.id === 3).pinned, true);
        tryCompare(list.itemAtIndex(0), "title", "Book club list");
        keyClick(Qt.Key_B);
        compare(list.currentIndex, 2);
        keyClick(Qt.Key_T);
        compare(list.currentIndex, 0);
        keyClick(Qt.Key_Menu);
        verify(page.menu.open);
        shot("menu");
        page.menu.close();
        page.sortMenu();
        page.menu.pick(1);
        compare(app.sortSetting.value, "title");
        tryCompare(list.itemAtIndex(1), "title", "Packing for Leeds");
    }

    function test_views() {
        const list = open(sample);
        keyClick(Qt.Key_Right);
        compare(page.view, "notes");
        compare(list.count, 2);
        keyClick(Qt.Key_Right);
        compare(page.view, "tasks");
        compare(list.count, 3);
        compare(list.currentItem.title, "Notes");
        compare(list.currentItem.detail, "Release checklist");
        shot("tasks");
        keyClick(Qt.Key_Space);
        compare(Store.tasks(app.notes).filter(t => t.checked).length, 2);
        compare(list.itemAtIndex(0).title, "Tag it");
        keyClick(Qt.Key_Right);
        compare(page.view, "folders");
        compare(list.count, 3);
        compare(list.itemAtIndex(2).title, "No folder");
        shot("folders");
        tryVerify(() => list.currentItem.activeFocus);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        verify(page.inFolder);
        compare(list.count, 1);
        compare(list.currentItem.title, "Packing for Leeds");
        keyClick(Qt.Key_Escape);
        verify(!page.inFolder);
        compare(page.view, "folders");
        keyClick(Qt.Key_Right);
        compare(page.view, "all");
    }

    function test_search() {
        const list = open(sample);
        keyClick(Qt.Key_S);
        type("leeds");
        compare(list.count, 1);
        keyClick(Qt.Key_Return);
        tryVerify(() => list.currentItem.activeFocus);
        keyClick(Qt.Key_Return);
        compare(pushed(2).noteId, 2);
    }

    function test_write() {
        open(sample);
        keyClick(Qt.Key_N);
        const note = pushed(2);
        tryVerify(() => note.editor.activeFocus);
        type("shopping");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_T, Qt.ControlModifier);
        type("milk");
        keyClick(Qt.Key_Return);
        type("bread");
        compare(note.editor.text, "shopping\n\u2610 milk\n\u2610 bread");
        keyClick(Qt.Key_T, Qt.ControlModifier);
        compare(note.editor.cursorPosition, note.editor.length);
        shot("write");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        type("end");
        note.commit();
        compare(app.notes.length, 4);
        compare(app.notes[0].content, "shopping\n- [ ] milk\n- [x] bread\nend");
        const box = findChild(note, "box");
        mouseClick(box);
        note.commit();
        compare(app.notes[0].content, "shopping\n- [x] milk\n- [x] bread\nend");
        verify(note.editor.activeFocus);
        keyClick(Qt.Key_Menu);
        verify(note.menu.open);
        shot("note-menu");
        note.menu.close();
        tryVerify(() => note.editor.activeFocus);
        // Ordinary letters remain in the document after an explicit menu.
        keyClick(Qt.Key_End, Qt.ControlModifier);
        const before = note.editor.text;
        type("m");
        compare(note.editor.text, before + "m");
        verify(!note.menu.open);
        keyClick(Qt.Key_Backspace);
        compare(note.editor.text, before);
        app.pageStack.pop();
        pushed(1);
        compare(app.notes.length, 4);
    }

    function test_openingChangesNothing() {
        const list = open([
            {
                id: 1,
                title: "a",
                content: "a\n* [X] odd",
                timestamp: 5
            }
        ]);
        keyClick(Qt.Key_Return);
        pushed(2);
        app.pageStack.pop();
        pushed(1);
        compare(app.notes[0].timestamp, 5);
        compare(app.notes[0].content, "a\n* [X] odd");
        verify(list.count === 1);
    }

    function test_emptied() {
        open(sample);
        keyClick(Qt.Key_Return);
        const note = pushed(2);
        note.editor.text = "";
        app.pageStack.pop();
        pushed(1);
        compare(app.notes.length, 2);
        keyClick(Qt.Key_L);
        pushed(2);
        app.pageStack.pop();
        pushed(1);
        compare(app.notes.length, 2);
    }

    function test_folder() {
        open(sample);
        keyClick(Qt.Key_F);
        verify(page.menu.open);
        page.menu.pick(2);
        const form = pushed(2);
        tryVerify(() => form.activeFocus || findChild(form, "input").activeFocus);
        type("work");
        keyClick(Qt.Key_Return);
        pushed(1);
        compare(app.notes.find(n => n.id === 1).tag, "work");
        app.newNote("work", "");
        const note = pushed(2);
        note.editor.text = "Filed";
        note.commit();
        compare(app.notes[0].tag, "work");
    }

    function test_delete() {
        const list = open(sample);
        keyClick(Qt.Key_D);
        tryCompare(list, "count", 2, 8000);
        compare(app.notes.some(n => n.id === 1), false);
    }

    // From Command: "note blue paint" is kept as it is.
    function test_aCommandWritesTheNote() {
        open([], "");
        app.openRoute("/new", JSON.stringify({
            text: "blue paint"
        }));
        tryVerify(() => app.pageStack.depth === 2 && !app.pageStack.busy);
        compare(app.pageStack.currentPage.editor.text, "blue paint");
        app.pageStack.currentPage.commit();
        compare(app.notes.length, 1);
        compare(app.notes[0].content, "blue paint");
    }

    function test_route() {
        open(sample, "/tasks");
        compare(page.view, "tasks");
        shot("none");
    }
}
