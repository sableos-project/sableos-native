import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."

// Vault at the Zinwa Q25's app size, over a shell in memory.
TestCase {
    id: suite

    name: "Vault"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    component Fake: QtObject {
        property bool open: false
        property bool pin: true
        property var launched: []
        property var focused: ({
                on: false,
                apps: []
            })
        property var student: ({
                on: false,
                days: [1, 2, 3, 4, 5],
                from: 480,
                to: 1020,
                allowed: []
            })
        property var all: ["Browser", "Camera", "Files", "Maps", "Notes", "Photos", "Reader"].map(name => ({
                    id: name.toLowerCase(),
                    name: name,
                    icon: "",
                    private: name === "Notes",
                    frozen: false,
                    offline: name === "Reader",
                    asleep: false,
                    sleeps: name === "Maps",
                    paused: false,
                    network: name !== "Files"
                }))

        function ask(method, types, values, done, failed) {
            if (method === "State") {
                done(JSON.stringify({
                    open: open,
                    pin: pin,
                    studying: student.on,
                    focus: focused,
                    student: student,
                    apps: open ? all : []
                }));
            } else if (method === "Open") {
                open = values[0] === "123406";
                done(open ? "" : "Incorrect PIN");
            } else if (method === "Close") {
                open = false;
                done();
            } else if (method === "Set") {
                all.find(a => a.id === values[0])[values[1]] = values[2];
                done();
            } else if (method === "SetModes") {
                focused = JSON.parse(values[0]);
                student = JSON.parse(values[1]);
                for (const a of all)
                    a.paused = focused.on && focused.apps.includes(a.id);
                done();
            } else if (method === "Launch") {
                launched.push(values[0]);
            }
        }
    }
    component FakeInspector: QtObject {
        property bool running: true
        property var asked: []

        function ask(method, types, values, done, failed) {
            asked.push(method + " " + values[0]);
            done(JSON.stringify(running ? {
                error: "",
                version: "12.4",
                target: 35,
                signer: "cb84069bd68116bafae5ee4ee5b08a567aa6d898404e7cb12f9e756df5cf5cab",
                signer_name: "Radio Company",
                installer: "com.aurora.store",
                permissions: ["android.permission.ACCESS_FINE_LOCATION", "android.permission.CAMERA", "android.permission.INTERNET", "android.permission.VIBRATE", "android.permission.SYSTEM_ALERT_WINDOW"],
                granted: ["android.permission.CAMERA", "android.permission.INTERNET", "android.permission.VIBRATE"],
                exposed: ["activity org.radio.Main", "activity org.radio.Share", "service org.radio.Play"],
                powers: ["notifications"],
                trackers: ["AppsFlyer"],
                native: ["arm64-v8a"],
                known_trackers: 30,
                first: false,
                changes: [
                    {
                        at: 1798000000,
                        kind: "tracker",
                        what: "AppsFlyer"
                    },
                    {
                        at: 1798000000,
                        kind: "version",
                        what: "12.4"
                    }
                ]
            } : {
                error: "asleep"
            }));
        }
    }
    Component {
        id: vaultApp

        VaultApp {
            width: 720
            height: 604
            service: Fake {}
            inspector: FakeInspector {}
        }
    }

    function makeApp(props) {
        const app = createTemporaryObject(vaultApp, suite, props || {});
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy && app.loaded);
        app.pageStack.currentPage.focusFirst();
        return app;
    }

    // W E R, S D F and Z X C are the Q25's digits, without Alt.
    function unlock(app) {
        for (const key of ["w", "e", "r", "s", "0", "f"])
            keyClick(key);
        keyClick(Qt.Key_Return);
        tryCompare(app, "open", true);
        wait(0);
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function test_onlyThePinOpensIt() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        compare(app.apps.length, 0);
        for (const key of ["1", "2", "3"])
            keyClick(key);
        compare(findChild(page, "pin").typed, "123");
        shot(app, "vault-pin");
        keyClick(Qt.Key_Return); // Too short: not even asked.
        compare(app.refusal, "");
        keyClick("4");
        keyClick(Qt.Key_Return);
        compare(findChild(page, "pinText").text, "Incorrect PIN");
        verify(!app.open);
        unlock(app);
        compare(app.apps.length, 7);
    }

    function test_withoutAPinThePasswordOpensIt() {
        const app = makeApp();
        app.service.pin = false;
        app.refresh();
        app.pageStack.currentPage.focusFirst();
        for (const key of "123406")
            keyClick(key);
        keyClick(Qt.Key_Return);
        verify(app.open);
    }

    function test_rulesFromTheMenu() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        unlock(app);
        const list = findChild(page, "apps");
        tryVerify(() => list.currentItem !== null && list.currentItem.activeFocus);
        compare(list.currentItem.title, "Notes");
        shot(app, "vault-open");
        keyClick(Qt.Key_Return);
        compare(app.service.launched, ["notes"]);

        keyClick("m");
        compare(page.rows.map(r => r.name), ["Maps"]);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        verify(page.menu.open);
        shot(app, "vault-menu");
        compare(page.menu.items.map(i => i.name), ["Ask for the PIN", "Make private", "Keep offline", "Put to sleep", "Put away", "Focus and Student mode", "Lock Vault"]);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        verify(app.service.all.find(a => a.id === "maps").offline);
    }

    function test_theOnesThePhoneNeedsOnlyAskForThePin() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        unlock(app);
        const maps = app.service.all.find(a => a.id === "maps");
        maps.needed = true;
        app.refresh();
        compare(page.choices(maps).map(c => c.name), ["Ask for the PIN", "Focus and Student mode", "Lock Vault"]);
        page.choices(maps)[0].act();
        verify(maps.guarded);
        const row = page.rows.find(r => r.id === "maps");
        compare(row.group, "Asking for the PIN");
        compare(page.detail(row), "Asks for the PIN");
        compare(page.choices(row)[0].name, "Stop asking for the PIN");
    }

    function open(app, name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    // The security page of an Android app, by its menu.
    function security(app) {
        app.service.all.find(a => a.id === "maps").id = "deckard.org.radio";
        app.refresh();
        const vault = app.pageStack.currentPage;
        const row = vault.rows.find(r => r.id === "deckard.org.radio");
        vault.choices(row).find(c => c && c.name === "App security").act();
        return open(app, "securityPage");
    }

    function test_whatAnAndroidAppCanDo() {
        const app = makeApp();
        unlock(app);
        verify(!app.pageStack.currentPage.choices(app.apps[0]).some(c => c && c.name === "App security"), "Android's apps only");
        const page = security(app);
        compare(app.inspector.asked, ["Look deckard.org.radio"]);
        const list = findChild(page, "facts");
        tryVerify(() => list.currentItem !== null && list.currentItem.activeFocus);
        const said = page.rows.map(r => r.title + "|" + r.detail);
        compare(said[0], "Installed by Aurora Store|Version 12.4, made for Android 15");
        verify(said[1].startsWith("Signed by Radio Company|CB84 069B"));
        verify(said.includes("Location|Not allowed"));
        verify(said.includes("Camera|Allowed"));
        verify(said.includes("Drawing over other apps|Only if you allow it in Android's settings"));
        verify(said.includes("Smaller permissions: 1|Such as vibrating or keeping the phone awake"));
        verify(said.includes("Reading notifications|"));
        verify(said.includes("Screens: 2|Main, Share"));
        verify(said.includes("AppsFlyer|Its code is in the app"));
        verify(said.some(s => s.startsWith("New tracker: AppsFlyer|")));
        shot(app, "vault-security");
        // The keys go through it all.
        for (let i = 1; i < said.length; i++)
            keyClick(Qt.Key_Down);
        verify(list.currentItem.title.startsWith("Updated to 12.4"));
        shot(app, "vault-security-end");
        app.lock();
        open(app, "vaultPage");
    }

    function test_withoutAndroidItSaysSo() {
        const app = makeApp();
        unlock(app);
        app.inspector.running = false;
        const page = security(app);
        verify(page.refusal.startsWith("Android is not running."));
        verify(findChild(page, "note").visible);
        app.inspector.running = true;
        page.forceActiveFocus();
        keyClick(Qt.Key_Return);
        compare(page.refusal, "");
        verify(page.rows.length > 0);
    }

    function test_focusModePausesTheChosen() {
        const app = makeApp();
        unlock(app);
        app.pageStack.currentPage.modes();
        const modes = open(app, "modesPage");
        tryVerify(() => findChild(modes, "focus").activeFocus);
        // Turned on with nothing chosen, it asks for the apps.
        keyClick(Qt.Key_Return);
        verify(app.service.focused.on);
        const choose = open(app, "choosePage");
        tryVerify(() => findChild(choose, "choices").currentItem.activeFocus);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(app.service.focused.apps, ["camera"]);
        verify(findChild(choose, "choices").currentItem.activeFocus);
        shot(app, "vault-choose");
        keyClick("n");
        compare(choose.rows.map(a => a.name), ["Notes"]);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        compare(app.service.focused.apps, ["camera", "notes"]);
        app.pageStack.pop();
        open(app, "modesPage");
        shot(app, "vault-modes");
        app.pageStack.pop();
        // A paused app does not open, private or not.
        const page = open(app, "vaultPage");
        page.focusRow(0);
        compare(page.rows[0].name, "Notes");
        keyClick(Qt.Key_Return);
        compare(app.service.launched, []);
        verify(page.menu.open);
        shot(app, "vault-paused");
    }

    function test_studentModeHasTimesAndDays() {
        const app = makeApp();
        unlock(app);
        app.pageStack.currentPage.modes();
        const modes = open(app, "modesPage");
        const student = () => app.service.student;
        findChild(modes, "student").toggled(true);
        verify(student().on && app.studying);
        findChild(modes, "from").forceActiveFocus();
        keyClick(Qt.Key_Right);
        compare(student().from, 495);
        for (const key of ["0", "7", "4", "0"])
            keyClick(key);
        compare(student().from, 460);
        keyClick(Qt.Key_Left);
        compare(student().from, 450);
        keyClick(Qt.Key_Down);
        for (const key of ["2", "5", "0", "0"] // No such hour.
        )
            keyClick(key);
        compare(student().to, 1020);
        keyClick(Qt.Key_Down);
        verify(findChild(modes, "days").activeFocus);
        keyClick(Qt.Key_Right);
        compare(student().days.length, 7);
        // The phone locked: only the PIN is left.
        app.service.open = false;
        app.refresh();
        open(app, "vaultPage");
    }

    function test_aPausedAppThatWasAskedForSaysSo() {
        const app = makeApp({
            route: "/app",
            routeParams: '{"app":"maps"}'
        });
        app.service.all.find(a => a.id === "maps").paused = true;
        unlock(app);
        tryVerify(() => app.pageStack.currentPage.menu.open);
        compare(app.pageStack.currentPage.menu.title, "Maps");
        compare(app.service.launched, []);
    }

    function test_whatWasAskedForOpensAfterThePin() {
        const app = makeApp({
            route: "/app",
            routeParams: '{"app":"notes"}'
        });
        unlock(app);
        compare(app.service.launched, ["notes"]);
        app.lock();
        verify(!app.open);
        compare(app.apps.length, 0);
    }
}
