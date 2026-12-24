import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."
import "../Agenda.js" as Agenda

// Tasks at the Zinwa Q25's app size, over a list in memory that answers as
// sabled does.
TestCase {
    id: suite

    name: "Tasks"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    component Kept: QtObject {
        property var tasks: []
        property int next: 0

        function ask(method, types, values, done, failed) {
            const find = id => tasks.find(t => t.id === id);
            switch (method) {
            case "List":
                return done(JSON.stringify(tasks));
            case "Save":
                const task = JSON.parse(values[0]);
                if (find(task.id))
                    Object.assign(find(task.id), task);
                else
                    tasks.push(Object.assign(task, {
                        id: ++next
                    }));
                return done(task.id);
            case "Tick":
                find(values[0]).done = values[1] ? Math.floor(Date.now() / 1000) : null;
                return done();
            case "Remove":
                tasks = tasks.filter(t => t.id !== values[0]);
                return done();
            }
            failed();
        }
    }
    Component {
        id: tasksApp

        TasksApp {
            id: app

            width: 720
            height: 604
            service: Kept {}
        }
    }

    readonly property date now: new Date()

    function on(days) {
        return Agenda.iso(Agenda.plus(now, days));
    }

    function makeApp(some) {
        const app = createTemporaryObject(tasksApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        for (const t of some || [])
            app.save(Agenda.blank(t));
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function week() {
        return makeApp([
            {
                title: "Renew passport",
                due: on(-2),
                important: true
            },
            {
                title: "Call the dentist",
                due: on(0),
                time: "14:30:00"
            },
            {
                title: "Water the plants",
                due: on(0),
                repeat: "weekly"
            },
            {
                title: "Pick up the parcel",
                due: on(1),
                time: "10:00:00",
                note: "Code is in Messages"
            },
            {
                title: "Read the lease"
            }
        ]);
    }

    function titles(page) {
        return page.rows.map(r => r.task.title);
    }

    function onPage(app, name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function test_groupedByDay() {
        const app = week();
        const page = app.pageStack.currentPage;
        compare(page.rows.map(r => r.section), ["Overdue", "Today", "Today", "Tomorrow", "Any time"]);
        compare(titles(page), ["Renew passport", "Call the dentist", "Water the plants", "Pick up the parcel", "Read the lease"]);
        compare(app.dueNow, 3);
        keyClick(Qt.Key_Down);
        shot(app, "tasks");
    }

    function test_typingAddsATask() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        verify(findChild(page, "empty").visible);
        shot(app, "tasks-empty");
        for (const c of "milk")
            keyClick(c);
        const entry = findChild(page, "entry");
        entry.text = "Call mum tomorrow 6pm";
        keyClick(Qt.Key_Return);
        compare(titles(page), ["Call mum"]);
        const task = page.rows[0].task;
        compare([task.due, task.time], [on(1), "18:00"]);
        compare(entry.text, "");
        verify(!entry.activeFocus);
    }

    // From Command: "-buy milk" waits in the entry line for Enter.
    function test_aCommandFillsTheEntry() {
        const app = week();
        app.pageStack.currentPage.show("done");
        app.openRoute("/new", JSON.stringify({
            text: "buy milk"
        }));
        const page = app.pageStack.currentPage;
        const entry = findChild(page, "entry");
        compare(entry.text, "buy milk");
        verify(entry.activeFocus);
        verify(titles(page).indexOf("buy milk") < 0);
        keyClick(Qt.Key_Return);
        tryVerify(() => titles(page).indexOf("buy milk") >= 0);
    }

    function test_datesInTypedWords() {
        // A Wednesday, at noon.
        const noon = new Date(2026, 11, 23, 12, 0);
        const read = text => {
            const t = Agenda.typed(text, noon);
            return [t.title, t.due, t.time];
        };
        compare(read("Buy milk"), ["Buy milk", null, null]);
        compare(read("Gym friday at 7:30am"), ["Gym", "2026-12-25", "07:30"]);
        compare(read("Bins on wednesday"), ["Bins", "2026-12-30", null]);
        compare(read("Take pills 9am"), ["Take pills", "2026-12-24", "09:00"]);
        compare(read("Take pills 21:15"), ["Take pills", "2026-12-23", "21:15"]);
        compare(read("Midnight snack 12am"), ["Midnight snack", "2026-12-24", "00:00"]);
        // Not times, and a task is never only a date.
        compare(read("Buy 12 eggs"), ["Buy 12 eggs", null, null]);
        compare(read("Pay 25:80"), ["Pay 25:80", null, null]);
        compare(read("tomorrow"), ["tomorrow", null, null]);
    }

    function test_spaceTicksAndTheListKeepsItsPlace() {
        const app = week();
        const page = app.pageStack.currentPage;
        const list = findChild(page, "tasks");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Space);
        compare(titles(page).indexOf("Call the dentist"), -1);
        tryVerify(() => list.currentIndex === 1 && list.activeFocus);
        keyClick(Qt.Key_Right);
        compare(titles(page), ["Call the dentist"]);
        compare(page.rows[0].section, "Done today");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        compare(titles(page), []);
        keyClick(Qt.Key_Left);
        verify(titles(page).indexOf("Call the dentist") > 0);
    }

    function test_editingSavesOnTheWayBack() {
        const app = week();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        const editor = onPage(app, "taskPage");
        compare(findChild(editor, "title").text, "Call the dentist");
        shot(app, "tasks-edit");
        tryVerify(() => findChild(editor, "due").activeFocus);
        keyClick(Qt.Key_Return);
        verify(editor.menu.open);
        shot(app, "tasks-due");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(editor.due, on(1));
        keyClick(Qt.Key_I);
        verify(editor.important);
        app.pageStack.pop();
        onPage(app, "tasksPage");
        const task = app.tasks.find(t => t.title === "Call the dentist");
        compare([task.due, task.time, task.important], [on(1), "14:30", true]);
        compare(app.tasks.length, 5);
    }

    function test_aNewTaskWithoutATitleIsNotKept() {
        const app = makeApp();
        app.pageStack.currentPage.open(Agenda.blank());
        const editor = onPage(app, "taskPage");
        tryVerify(() => findChild(editor, "title").activeFocus);
        app.pageStack.pop();
        onPage(app, "tasksPage");
        compare(app.tasks.length, 0);
    }

    function test_deleting() {
        const app = week();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_D);
        compare(app.tasks.length, 4);
        compare(titles(page)[0], "Call the dentist");
    }
}
