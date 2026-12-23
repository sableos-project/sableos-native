import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."
import "../sable/Hosts.js" as Hosts

// Saved SSH hosts, at the Zinwa Q25's app size.
TestCase {
    id: suite

    name: "TerminalHosts"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    component Kept: QtObject {
        property var value
    }
    Component {
        id: terminalApp

        TerminalApp {
            width: 720
            height: 604
            fontSize: Kept {
                value: 20
            }
            colorScheme: Kept {
                value: "dark"
            }
            extraKeys: Kept {
                value: true
            }
            hosts: Kept {
                value: JSON.stringify([
                    {
                        name: "Build machine",
                        host: "192.168.1.20",
                        user: "me",
                        port: 22
                    },
                    {
                        name: "",
                        host: "server.example",
                        user: "",
                        port: 2222
                    }
                ])
            }
        }
    }

    function makeApp() {
        const app = createTemporaryObject(terminalApp, suite);
        onPage(app, "");
        tryVerify(() => app.pageStack.currentPage.currentView !== null);
        app.pageStack.currentPage.focusTerminal();
        return app;
    }

    function onPage(app, name) {
        tryVerify(() => app.pageStack.currentPage && app.pageStack.currentPage.objectName === name && app.pageStack.currentPage.status === PageStatus.Active && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function openHosts(app) {
        app.pageStack.currentPage.openHosts();
        const page = onPage(app, "hostsPage");
        page.forceActiveFocus();
        return page;
    }

    function test_enterConnectsInANewSession() {
        const app = makeApp();
        openHosts(app);
        shot(app, "terminal-hosts");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        onPage(app, "");
        compare(app.sessions.length, 2);
        compare(app.currentSession.sent, [
            {
                input: "ssh me@192.168.1.20\r"
            }
        ]);
    }

    function test_aHostIsAdded() {
        const app = makeApp();
        openHosts(app);
        keyClick(Qt.Key_N);
        const page = onPage(app, "hostPage");
        tryVerify(() => findChild(page, "host").activeFocus);
        findChild(page, "host").text = "root@nas:2200";
        keyClick(Qt.Key_Down);
        verify(findChild(page, "user").activeFocus);
        findChild(page, "name").text = "Storage";
        shot(app, "terminal-host");
        page.save();
        onPage(app, "hostsPage");
        compare(Hosts.read(app.hosts.value)[2], {
            name: "Storage",
            host: "nas",
            user: "root",
            port: 2200
        });
    }

    function test_whatIsNoAddressIsNotKept() {
        for (const host of ["", "-oProxyCommand=x", "a b", "a;reboot", "$(x)", "`x`", "a'b"])
            verify(Hosts.problem({
                host: host
            }) !== "", host);
        for (const user of ["-l", "a b", "x;y", "$USER"])
            verify(Hosts.problem({
                host: "a",
                user: user
            }) !== "", user);
        verify(Hosts.problem({
            host: "a",
            port: "22;x"
        }) !== "");
        verify(Hosts.problem({
            host: "a",
            port: 70000
        }) !== "");
        compare(Hosts.problem({
            host: "server-1.example.com",
            user: "me",
            port: 22
        }), "");
        // Not from a changed setting either.
        compare(Hosts.read('[{"host":"a;b"},{"host":"ok"}]').length, 1);
        compare(Hosts.read("nonsense"), []);
    }

    function test_commands() {
        const nas = Hosts.parse("root@nas:2200");
        compare(Hosts.connect(nas), "ssh -p 2200 root@nas");
        verify(/; ssh-copy-id -p 2200 root@nas$/.test(Hosts.trust(nas)));
        compare(Hosts.parse("a b"), null);
    }
}
