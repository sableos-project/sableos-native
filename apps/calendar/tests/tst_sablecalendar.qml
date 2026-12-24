import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import "../CalendarLogic.js" as Logic
import "../sable/Days.js" as Days
import ".."

// SableOS's calendar on the Q25's screen.
TestCase {
    id: testCase

    name: "SableCalendar"
    when: windowShown
    visible: true
    width: 720
    height: 650

    property var app
    property var page
    // A folder for pictures; none unless asked for.
    property string shots

    Component {
        id: appComponent
        CalendarApp {
            width: 720
            height: 650
        }
    }

    function ev(id, extra) {
        return Object.assign({
            id: id,
            title: "Event " + id,
            date: "2026-12-22",
            time: "10:00",
            endTime: "11:00",
            allDay: false,
            recurring: "none",
            reminder: 0,
            description: ""
        }, extra || {});
    }

    readonly property var sample: [ev(1, {
            title: "Planning call",
            time: "14:00",
            endTime: "14:30",
            location: "Studio B"
        }), ev(2, {
            title: "Design review",
            time: "14:15",
            endTime: "15:30"
        }), ev(3, {
            title: "Alex's birthday",
            allDay: true
        }), ev(4, {
            title: "Swimming",
            date: "2026-12-01",
            time: "18:00",
            endTime: "19:00",
            recurring: "weekly"
        }), ev(5, {
            title: "Dentist",
            date: "2026-12-24",
            time: "09:00",
            endTime: "09:45"
        }), ev(6, {
            title: "Night train",
            date: "2026-12-23",
            time: "22:30",
            endTime: "06:15"
        })]

    function open(events) {
        Calendar.reset(events);
        app = createTemporaryObject(appComponent, testCase);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        page = app.pageStack.currentPage;
        page.date = new Date(2026, 11, 22, 12);
        page.forceActiveFocus();
        tryVerify(() => page.activeFocus);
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
        grabImage(app).save(shots + "/calendar-" + name + ".png");
    }

    function key() {
        return Logic.dateKey(page.date);
    }

    function test_days() {
        const dec = new Date(2026, 11, 22, 12);
        compare(Logic.dateKey(Days.weekStart(dec, 1)), "2026-12-21");
        compare(Logic.dateKey(Days.weekStart(dec, 0)), "2026-12-20");
        const days = Days.monthDays(dec, 1);
        compare(days.length, 35);
        compare(Logic.dateKey(days[0]), "2026-11-30");
        compare(Logic.dateKey(Days.plusMonths(new Date(2026, 0, 31, 12), 1)), "2026-02-28");
        const blocks = Days.blocks(sample.slice(0, 3), "2026-12-22");
        compare(blocks.map(b => [b.event.id, b.lane, b.lanes]), [[1, 0, 2], [2, 1, 2]]);
        compare(Days.span(sample[5], "2026-12-23"), {
            from: 1350,
            to: 1440
        });
        compare(Days.typedTime("0930"), {
            hour: 9,
            minute: 30
        });
        compare(Days.typedTime("2560"), null);
        compare(Days.agenda(sample, dec, 8).filter(e => e.event.id === 4).map(e => e.day), ["2026-12-22", "2026-12-29"]);
    }

    function test_monthMovesByKeys() {
        open(sample);
        compare(page.titleText, "December 2026");
        shot("month");
        keyClick(Qt.Key_Right);
        compare(key(), "2026-12-23");
        keyClick(Qt.Key_Down);
        compare(key(), "2026-12-30");
        keyClick(Qt.Key_Space);
        compare(key(), "2027-01-30");
        keyClick(Qt.Key_P);
        compare(key(), "2026-12-30");
        keyClick(Qt.Key_T);
        compare(key(), Logic.dateKey(new Date()));
        mouseClick(findChild(app, "day-" + key()));
        compare(page.view, "day");
    }

    function test_weekAndDayGoThroughEvents() {
        open(sample);
        keyClick(Qt.Key_W);
        compare(page.view, "week");
        verify(findChild(app, "event-1"));
        shot("week");
        keyClick(Qt.Key_D);
        shot("day");
        const view = findChild(app, "calendarView").item;
        keyClick(Qt.Key_Down);
        compare(view.pickedEvent.id, 3);
        keyClick(Qt.Key_Down);
        compare(view.pickedEvent.id, 1);
        keyClick(Qt.Key_Return);
        const sheet = pushed(2);
        compare(sheet.event.title, "Planning call");
        shot("event");
        keyClick(Qt.Key_E);
        const form = pushed(3);
        compare(form.start, 14 * 60);
        compare(form.length, 30);
    }

    function test_aNewEventWithKeysAlone() {
        open([]);
        keyClick(Qt.Key_N);
        const form = pushed(2);
        tryVerify(() => findChild(form, "title").input.activeFocus);
        for (const c of "lunch")
            keyClick(c);
        keyClick(Qt.Key_Down);
        const day = findChild(form, "day");
        verify(day.activeFocus);
        keyClick(Qt.Key_Right);
        compare(Logic.dateKey(form.date), "2026-12-23");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        const start = findChild(form, "start");
        verify(start.activeFocus);
        shot("form");
        for (const c of "1315")
            keyClick(c);
        compare(form.start, 13 * 60 + 15);
        keyClick(Qt.Key_Right);
        compare(form.start, 13 * 60 + 30);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Right);
        compare(form.length, 75);
        app.pageStack.pop();
        pushed(1);
        compare(Calendar.events.length, 1);
        const event = Calendar.events[0];
        compare([event.title, event.date, event.time, event.endTime], ["lunch", "2026-12-23", "13:30", "14:45"]);
    }

    // From Command: "+dentist friday".
    function test_aCommandFillsTheTitle() {
        open([]);
        app.openRoute("/new", JSON.stringify({
            title: "dentist friday"
        }));
        const form = pushed(2);
        compare(findChild(form, "title").text, "dentist friday");
        compare(form.start % 60, 0);
        app.pageStack.pop();
        pushed(1);
        compare(Calendar.events.map(e => e.title), ["dentist friday"]);
    }

    function test_anUntitledOrDroppedEventIsNotKept() {
        open([]);
        keyClick(Qt.Key_N);
        let form = pushed(2);
        app.pageStack.pop();
        pushed(1);
        keyClick(Qt.Key_N);
        form = pushed(2);
        findChild(form, "title").text = "No";
        mouseClick(findChild(form, "titleIcon"));
        pushed(1);
        compare(Calendar.events.length, 0);
    }

    function test_editingKeepsWhatIsNotShown() {
        open([ev(1, {
                extra: "kept"
            })]);
        app.editEvent(Calendar.events[0]);
        let form = pushed(2);
        app.pageStack.pop();
        pushed(1);
        compare(Calendar.events[0].extra, "kept");
        app.editEvent(Calendar.events[0]);
        form = pushed(2);
        form.recurring = "weekly";
        app.pageStack.pop();
        pushed(1);
        compare(Calendar.events[0].recurring, "weekly");
        compare(Calendar.events[0].extra, "kept");
    }

    function test_agendaAndSearch() {
        open(sample);
        keyClick(Qt.Key_A);
        const list = findChild(app, "agendaList");
        verify(list.count > 6);
        shot("agenda");
        keyClick(Qt.Key_S);
        for (const c of "dent")
            keyClick(c);
        tryCompare(list, "count", 1);
        keyClick(Qt.Key_Return);
        verify(list.currentItem.activeFocus);
        keyClick(Qt.Key_Return);
        compare(pushed(2).event.title, "Dentist");
        keyClick(Qt.Key_D);
        pushed(1);
        verify(!Calendar.events.some(e => e.title === "Dentist"));
    }

    function test_menuShowsTheKeys() {
        open(sample);
        mouseClick(findChild(app, "titleIcon2"));
        verify(page.menu.open);
        shot("menu");
    }
}
