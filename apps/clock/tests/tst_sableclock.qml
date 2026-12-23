import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import "../sable/Typed.js" as Typed
import ".."

// SableOS's clock on the Q25's screen.
TestCase {
    id: testCase

    name: "SableClock"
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
        ClockApp {
            width: 720
            height: 650
        }
    }

    function init() {
        Alarms.reset();
        Settings.values = {};
    }

    function open() {
        app = createTemporaryObject(appComponent, testCase);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        page = app.pageStack.currentPage;
        waitForRendering(page);
    }

    function withAlarms() {
        Alarms.createAlarm("17:40", "Leave for dinner", []);
        Alarms.createAlarm("06:45", "Alarm", [1, 2, 3, 4, 5]);
        Alarms.createAlarm("08:30", "Alarm", [0, 6]);
        open();
        const list = findChild(page, "alarmList");
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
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
        grabImage(app).save(shots + "/clock-" + name + ".png");
    }

    function type(text) {
        for (const c of text)
            keyClick(c);
    }

    function test_typed() {
        compare(Typed.time("645"), {
            hour: 6,
            minute: 45
        });
        compare(Typed.time("2460"), null);
        compare(Typed.seconds("530"), 330);
        compare(Typed.seconds("90"), 90);
        compare(Typed.shown("530"), "00:05:30");
        compare(Typed.lengthText(5400), "1 h 30 min");
    }

    function test_alarms() {
        const list = withAlarms();
        compare(list.count, 3);
        compare(list.itemAtIndex(0).detail, "Weekdays");
        compare(list.itemAtIndex(2).detail, "Leave for dinner, Once");
        shot("alarms");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        compare(Alarms.alarms.find(a => a.time === "08:30").enabled, false);
        tryVerify(() => list.currentIndex === 1 && list.currentItem.activeFocus);
        mouseClick(findChild(list.currentItem, "switch"));
        compare(Alarms.alarms.find(a => a.time === "08:30").enabled, true);
        keyClick(Qt.Key_Menu);
        verify(page.menu.open);
        page.menu.close();
        keyClick(Qt.Key_D);
        tryCompare(list, "count", 2, 8000);
    }

    function test_newAlarm() {
        open();
        compare(findChild(page, "alarmList").count, 0);
        verify(findChild(page, "empty").visible);
        keyClick(Qt.Key_N);
        const form = pushed(2);
        const time = findChild(form, "time");
        tryVerify(() => time.activeFocus);
        type("0645");
        compare(form.hour, 6);
        compare(form.minute, 45);
        keyClick(Qt.Key_P);
        compare(form.hour, 18);
        keyClick(Qt.Key_A);
        compare(form.hour, 6);
        keyClick(Qt.Key_Right);
        compare(form.minute, 50);
        keyClick(Qt.Key_Left);
        compare(form.minute, 45);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Right);
        compare(form.repeat, [1, 2, 3, 4, 5]);
        keyClick(Qt.Key_Down);
        const days = findChild(form, "days");
        tryVerify(() => days.activeFocus);
        while (days.order[days.current] !== 5)
            keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Space);
        compare(form.repeat, [1, 2, 3, 4]);
        shot("form");
        keyClick(Qt.Key_Down);
        type("gym");
        keyClick(Qt.Key_Return);
        pushed(1);
        compare(Alarms.alarms.length, 1);
        compare(Alarms.alarms[0].time, "06:45");
        compare(Alarms.alarms[0].label, "gym");
        compare(Alarms.alarms[0].repeat, [1, 2, 3, 4]);
    }

    function test_onlyLookedAt() {
        const list = withAlarms();
        keyClick(Qt.Key_N);
        pushed(2);
        app.pageStack.pop();
        pushed(1);
        compare(list.count, 3);
        Alarms.updateAlarm(Alarms.alarms[0].id, {
            enabled: false
        });
        list.currentIndex = 2;
        list.currentItem.forceActiveFocus();
        keyClick(Qt.Key_Return);
        const form = pushed(2);
        compare(form.hour, 17);
        app.pageStack.pop();
        pushed(1);
        // An alarm that was off stays off when nothing was changed.
        compare(Alarms.alarms[0].enabled, false);
    }

    function test_editSaves() {
        withAlarms();
        keyClick(Qt.Key_Return);
        const form = pushed(2);
        tryVerify(() => findChild(form, "time").activeFocus);
        type("0700");
        app.pageStack.pop();
        pushed(1);
        verify(Alarms.alarms.some(a => a.time === "07:00"));
        verify(!Alarms.alarms.some(a => a.time === "06:45"));
    }

    function test_timer() {
        open();
        keyClick(Qt.Key_T);
        compare(page.view, "timer");
        tryVerify(() => page.item.activeFocus);
        // On the Q25: D, R and 0.
        type("dr0");
        compare(findChild(page, "timerText").text, "00:05:30");
        compare(findChild(page, "timerHint").text, "5 min 30 s");
        shot("timer");
        keyClick(Qt.Key_Return);
        verify(app.countdown.running);
        compare(app.countdown.total, 330);
        shot("timer-on");
        keyClick(Qt.Key_Up);
        verify(app.countdown.running);
        verify(app.countdown.remaining > 380);
        keyClick(Qt.Key_Space);
        verify(!app.countdown.running);
        keyClick(Qt.Key_Down);
        verify(app.countdown.remaining <= 330);
        keyClick(Qt.Key_R);
        compare(app.countdown.remaining, 0);
        waitForRendering(page);
        mouseClick(findChild(page, "length"));
        compare(app.countdown.total, 60);
        keyClick(Qt.Key_R);
    }

    function test_stopwatch() {
        open();
        keyClick(Qt.Key_S);
        tryVerify(() => page.item.activeFocus);
        keyClick(Qt.Key_Space);
        verify(app.stopwatch.running);
        wait(30);
        keyClick(Qt.Key_L);
        wait(30);
        keyClick(Qt.Key_L);
        compare(app.stopwatch.laps.length, 2);
        keyClick(Qt.Key_Space);
        verify(!app.stopwatch.running);
        shot("stopwatch");
        keyClick(Qt.Key_R);
        compare(app.stopwatch.elapsed, 0);
        compare(findChild(page, "lapList").count, 0);
    }

    function test_world() {
        open();
        keyClick(Qt.Key_Left);
        compare(page.view, "world");
        const list = findChild(page, "cityList");
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        compare(list.count, 4);
        shot("world");
        keyClick(Qt.Key_J);
        compare(app.cities[1].name, "New York");
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_N);
        const city = pushed(2);
        tryVerify(() => findChild(city, "search").activeFocus);
        type("leeds");
        compare(findChild(city, "cities").count, 0);
        for (let i = 0; i < 5; i++)
            keyClick(Qt.Key_Backspace);
        type("dubl");
        shot("city");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        pushed(1);
        compare(app.cities[4].name, "Dublin");
        keyClick(Qt.Key_Right);
        compare(page.view, "alarms");
    }
}
