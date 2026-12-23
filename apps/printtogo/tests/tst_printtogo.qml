import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."

// Print To Go at the Zinwa Q25's app size, over a printer in memory.
TestCase {
    id: suite

    name: "PrintToGo"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    component Fake: QtObject {
        property var said: ({
                on: false,
                off: "owner",
                name: "Sable Print To Go (Zinwa Q25)",
                left: 0,
                coming: null,
                prints: []
            })
        property bool wifi: true

        function ask(method, types, values, done, failed) {
            if (method === "Turn") {
                said.on = values[0] && wifi;
                said.left = said.on ? 10 : 0;
                said.off = values[0] && !wifi ? "wifi" : "owner";
            } else if (method === "Remove") {
                said.prints = said.prints.filter(p => p.name !== values[0]);
            }
            done(JSON.stringify(said));
        }
    }
    Component {
        id: printApp

        PrintToGoApp {
            property string opened

            function read(print) {
                opened = print.path;
            }

            width: 720
            height: 604
            service: Fake {}
        }
    }

    function makeApp() {
        const app = createTemporaryObject(printApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function test_spaceTurnsItOnAndOff() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        verify(findChild(page, "help").visible);
        shot(app, "print-off");
        keyClick(Qt.Key_Space);
        verify(app.printer.on);
        compare(findChild(page, "power").detail, "Turns off in 10 minutes if nothing is printed");
        keyClick(Qt.Key_Return);
        verify(!app.printer.on);
    }

    function test_withoutWifiItSaysSo() {
        const app = makeApp();
        app.service.wifi = false;
        keyClick(Qt.Key_Space);
        verify(!app.printer.on);
        compare(findChild(app.pageStack.currentPage, "power").detail, "Connect to Wi-Fi first");
    }

    function test_printsOpenAndGo() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const now = Math.floor(Date.now() / 1000);
        app.service.said.prints = [
            {
                name: "Boarding pass 2026-12-23 1305.pdf",
                path: "/p/Boarding pass 2026-12-23 1305.pdf",
                size: 84000,
                time: now
            },
            {
                name: "Recipe (2).pdf",
                path: "/p/Recipe (2).pdf",
                size: 2400000,
                time: now - 400000
            }
        ];
        app.turn(true);
        const list = findChild(page, "prints");
        tryCompare(list, "count", 2);
        verify(!findChild(page, "help").visible);
        page.forceActiveFocus();
        keyClick(Qt.Key_Down);
        shot(app, "print-on");
        compare(list.currentItem.title, "Boarding pass");
        keyClick(Qt.Key_Return);
        compare(app.opened, "/p/Boarding pass 2026-12-23 1305.pdf");
        keyClick(Qt.Key_Down);
        compare(list.currentItem.title, "Recipe");
        keyClick(Qt.Key_D);
        compare(app.printer.prints.length, 1);
        keyClick(Qt.Key_Space);
        verify(!app.printer.on);
    }
}
