import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."

// Spaces at the Zinwa Q25's app size, over a Work space in memory.
TestCase {
    id: suite

    name: "Spaces"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    component Fake: QtObject {
        property string pin
        property bool on: false
        property var settings: ({
                pause: "never",
                personal: false
            })
        property var apps: [["shipwright-pacific", "Browser"], ["files", "Files"], ["notes", "Notes"]].map(([id, name]) => ({
                    id: id,
                    name: name,
                    "in": false
                }))

        function ask(method, types, values, done, failed) {
            switch (method) {
            case "State":
                return done(JSON.stringify(Object.assign({
                    made: pin !== "",
                    on: on,
                    apps: apps
                }, settings)));
            case "Make":
                pin = values[0];
                on = true;
                apps.forEach(a => a.in = true);
                return done("");
            case "Open":
                on = values[0] === pin;
                return done(on ? "" : "That is not the Work PIN");
            case "ChangePin":
                if (values[0] !== pin)
                    return done("That is not the Work PIN");
                pin = values[1];
                return done("");
            case "Pause":
                on = false;
                break;
            case "SetApp":
                apps.find(a => a.id === values[0]).in = values[1];
                break;
            case "SetPause":
                settings.pause = values[0];
                break;
            case "SetPersonal":
                settings.personal = values[0];
                break;
            case "Remove":
                pin = "";
                on = false;
                break;
            }
            done();
        }
    }
    Component {
        id: spacesApp

        SpacesApp {
            property var started: []

            function start(id) {
                started = started.concat([id]);
            }

            width: 720
            height: 604
            service: Fake {}
        }
    }

    function makeApp(service, props) {
        const app = createTemporaryObject(spacesApp, suite, props || {});
        Object.assign(app.service, service || {});
        app.refresh();
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy && app.loaded);
        wait(0);
        app.pageStack.currentPage.focusFirst();
        return app;
    }

    function type(pin) {
        for (const key of pin)
            keyClick(key);
        keyClick(Qt.Key_Return);
        wait(0);
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function test_makingWork() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        verify(findChild(page, "welcome").visible);
        shot(app, "work-welcome");
        keyClick(Qt.Key_Return);
        wait(0);
        shot(app, "work-pin");
        type("314159");
        type("314158");
        verify(!app.work.made);
        compare(findChild(page, "pinText").text, "The two were not the same. Choose one again.");
        type("314159");
        type("314159");
        verify(app.work.on);
        compare(app.service.pin, "314159");
        tryCompare(page, "_place", "on");
        shot(app, "work-on");
        keyClick(Qt.Key_Return);
        compare(app.started, ["work-shipwright-pacific"]);
    }

    function test_pausedItAsksForItsPin() {
        const app = makeApp({
            pin: "314159"
        }, {
            route: "/app",
            routeParams: '{"app":"work-notes"}'
        });
        const page = app.pageStack.currentPage;
        type("271828");
        compare(findChild(page, "pinText").text, "That is not the Work PIN");
        verify(!app.work.on);
        type("314159");
        verify(app.work.on);
        compare(app.started, ["work-notes"]);
        keyClick(Qt.Key_P);
        verify(!app.work.on);
    }

    function test_settings() {
        const app = makeApp({
            pin: "314159",
            on: true
        });
        const page = app.pageStack.currentPage;
        const list = findChild(page, "rows");
        const go = title => {
            list.currentIndex = page.rows.findIndex(r => r.title === title);
            list.forceActiveFocus();
            list.currentItem.forceActiveFocus();
            keyClick(Qt.Key_Return);
        };
        go("Pause by itself");
        verify(page.menu.open);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(app.work.pause, "lock");
        go("My Downloads in Work");
        verify(app.work.personal);
        go("Change the Work PIN");
        wait(0);
        type("314159");
        type("161803");
        type("161803");
        compare(app.service.pin, "161803");
        tryCompare(findChild(page, "said"), "text", "The Work PIN is changed.");
        go("Remove Work");
        keyClick(Qt.Key_Return); // Keep Work, first.
        verify(app.work.made);
        go("Remove Work");
        keyClick(Qt.Key_Down);
        shot(app, "work-remove");
        keyClick(Qt.Key_Return);
        verify(!app.work.made);
    }
}
