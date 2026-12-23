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
        property var all: ["Browser", "Camera", "Files", "Maps", "Notes", "Photos", "Reader"].map(name => ({
                    id: name.toLowerCase(),
                    name: name,
                    icon: "",
                    private: name === "Notes",
                    frozen: false,
                    offline: name === "Reader",
                    network: name !== "Files"
                }))

        function ask(method, types, values, done, failed) {
            if (method === "State") {
                done(JSON.stringify({
                    open: open,
                    pin: pin,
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
            } else if (method === "Launch") {
                launched.push(values[0]);
            }
        }
    }
    Component {
        id: vaultApp

        VaultApp {
            width: 720
            height: 604
            service: Fake {}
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
        compare(page.menu.items.map(i => i.name), ["Make private", "Keep offline", "Put away", "Lock Vault"]);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        verify(app.service.all.find(a => a.id === "maps").offline);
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
