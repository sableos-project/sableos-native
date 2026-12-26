import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "../sable/Places.js" as Places
import "../sable/Access.js" as Access
import "../sable/ui/Look.js" as Look
import ".."

// SableOS's own pages of Settings (apps/settings/sable).
TestCase {
    id: testCase

    name: "SableSettings"
    when: windowShown
    visible: true
    width: 1440
    height: 2400

    Component {
        id: appComponent

        SettingsApp {
            width: 720
            height: 720
        }
    }

    function init() {
        Settings.reset();
        Apps.reset();
        Permissions.reset();
        Modem.reset();
        Navigation.reset();
        Security.reset();
        AndroidApps.reset();
        PortalPermissions.reset();
    }

    function start(size) {
        const app = createTemporaryObject(appComponent, testCase, size || {});
        tryVerify(() => app.pageStack.currentPage !== null);
        tryCompare(app.pageStack.currentPage, "status", PageStatus.Active);
        if (size)
            app.pageStack.currentPage.design.dpi = size.dpi;
        return app;
    }

    function open(name) {
        const app = start();
        verify(app.openPage(name, PageStackAction.Immediate));
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.status === PageStatus.Active);
        return app;
    }

    function topPage(app, name) {
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.objectName === name, 3000, name);
        return app.pageStack.currentPage;
    }

    function row(page, id) {
        const found = page.list.shown.find(r => r.id === id);
        verify(found, id);
        return found;
    }

    function press(page, id) {
        page.list.press(row(page, id), page.list.shown.findIndex(r => r.id === id));
    }

    function rowsOf(app) {
        return findChild(app.pageStack.currentPage, "rows");
    }

    // Nothing Marathon lists is lost, and all of it has an icon there is.
    function test_everythingHasAPlace() {
        const ids = Places.everything().map(Places.idOf);
        const placed = [].concat(...Places.grouped(Places.everything()).map(g => g.entries.map(Places.idOf)));
        compare(placed.concat(Places.inside).sort(), ids.slice().sort());
        for (const id of ids)
            verify(Look.glyphs[Places.icons[id]], id);
        for (const p of Logic.permissionNames)
            verify(Look.glyphs[Access.icon(p)], p);
        compare(Places.grouped([
            {
                page: "newthing",
                title: "New"
            }
        ])[0].entries.length, 1);
    }

    function test_mainList() {
        const app = start();
        const list = rowsOf(app);
        compare(list.shown[0].id, "wifi");
        compare(list.shown[0].section, "Used most");
        verify(!list.shown.some(r => r.id === "permissions"));
        compare(list.shown.find(r => r.id === "security").title, "Security and privacy");
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
    }

    function test_openAndBack() {
        const app = start();
        rowsOf(app).shown.find(r => r.id === "security").act();
        const page = topPage(app, "sableSecurityPage");
        tryVerify(() => page.list.currentItem && page.list.currentItem.activeFocus);
        keyClick(Qt.Key_Return);
        topPage(app, "lockPage");
        app.handleBack();
        topPage(app, "sableSecurityPage");
        app.handleBack();
        topPage(app, "mainPage");
    }

    // Typing searches, in everyday words, and Enter opens the first.
    function test_search() {
        const app = start();
        const list = rowsOf(app);
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        for (const k of ["g", "p", "s"])
            keyClick(k);
        tryCompare(list, "count", 1);
        compare(list.shown[0].id, "permissions");
        keyClick(Qt.Key_Return);
        topPage(app, "accessPage");
    }

    // What is called so comes first.
    function test_searchOrder() {
        const found = Places.search("priv").map(Places.idOf);
        compare(found.slice(0, 2).sort(), ["privacyswitch", "security"]);
        verify(found.indexOf("permissions") > 1);
        compare(Places.search(""), []);
    }

    function test_searchNothing() {
        const app = start();
        const list = rowsOf(app);
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        for (const k of ["q", "z", "x"])
            keyClick(k);
        tryCompare(list, "count", 0);
        tryVerify(() => findChild(app, "noResults").visible);
        keyClick(Qt.Key_Escape);
        tryVerify(() => list.count > 10);
    }

    // Every link other apps use still lands.
    function test_links_data() {
        return [
            {
                tag: "security",
                name: "sableSecurityPage"
            },
            {
                tag: "permissions",
                name: "accessPage"
            },
            {
                tag: "permissions/camera",
                name: "accessAppsPage"
            },
            {
                tag: "android",
                name: "androidPage"
            }
        ];
    }

    function test_links(data) {
        const app = start();
        verify(app.openLink(data.tag, {}, PageStackAction.Immediate));
        topPage(app, data.name);
    }

    function test_lock() {
        const app = open("security");
        press(app.pageStack.currentPage, "lock");
        const page = topPage(app, "lockPage");
        compare(row(page, "pin").value, "Add");
        press(page, "delay");
        tryCompare(page.list, "opened", "delay");
        const choice = row(page, "delay-3");
        compare(choice.name, "1 minute");
        press(page, "delay-3");
        compare(Settings.autoLockTimeout, 60);
        compare(row(page, "delay").value, "1 minute");
        compare(page.list.opened, "");
        // Back closes the choices, not the page.
        press(page, "delay");
        app.handleBack();
        compare(page.list.opened, "");
        compare(app.pageStack.currentPage, page);
        const was = Settings.showNotificationsOnLockScreen;
        press(page, "notifications");
        compare(Settings.showNotificationsOnLockScreen, !was);
    }

    // A wrong password brings the dialog back with the PIN in it.
    function test_pin() {
        const app = open("security");
        press(app.pageStack.currentPage, "lock");
        const page = topPage(app, "lockPage");
        page.setPin("123456", "wrong");
        compare(Security.calls, [["set", "123456", "wrong"]]);
        verify(row(page, "pin").busy);
        Security.authenticationFailed("No");
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage !== page);
        compare(app.pageStack.currentPage.pin, "123456");
        compare(app.pageStack.currentPage.error, "No");
        compare(page.pending, "");
    }

    function test_accessByType() {
        const app = open("permissions/location");
        const page = topPage(app, "accessAppsPage");
        compare(row(page, "weather").on, false);
        press(page, "weather");
        compare(Permissions.calls, [["weather", "location", true, true]]);
        compare(row(page, "weather").on, true);
        compare(page.list.shown[0].id, "weather");
    }

    // The microphone's switch does not stop SableOS's apps yet, and says so.
    function test_accessSaysWhatItDoesNotDo() {
        Apps.append({
            id: "notes2",
            name: "Notes",
            icon: "",
            version: "1",
            isProtected: false
        });
        AndroidApps.permissionApps = {
            microphone: [
                {
                    pkg: "org.x",
                    label: "X",
                    granted: true,
                    fixed: false
                }
            ]
        };
        const page = topPage(open("permissions/microphone"), "accessAppsPage");
        compare(page.list.shown[0].id, "shownOnly");
        press(page, "deckard.org.x");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setPermission", "org.x", "microphone", false]);
        const none = topPage(open("permissions/sms"), "accessAppsPage");
        compare(none.list.count, 0);
    }

    function test_accessByApp() {
        const app = open("permissions");
        const page = topPage(app, "accessPage");
        tryVerify(() => page.list.currentItem && page.list.currentItem.activeFocus);
        keyClick(Qt.Key_Right);
        compare(page.view, "app");
        press(page, "weather");
        const weather = topPage(app, "appAccessPage");
        compare(weather.title, "Weather");
        compare(weather.list.shown.map(r => r.id), ["network", "location"]);
        compare(row(weather, "network").on, true);
        press(weather, "network");
        compare(Permissions.calls[0], ["weather", "network", false, true]);
        app.pageStack.pop(undefined, PageStackAction.Immediate);
        press(page, "deckard.org.fdroid.fdroid");
        const droid = topPage(app, "appAccessPage");
        compare(droid.list.shown.map(r => r.id), ["bluetooth", "camera"]);
        verify(row(droid, "camera").busy);
        press(droid, "camera");
        verify(!AndroidApps.calls.some(c => c[0] === "setPermission"));
        press(droid, "bluetooth");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setPermission", "org.fdroid.fdroid", "bluetooth", false]);
    }

    function test_limits() {
        Security.dataEncryption = "pin";
        Security.remoteConnection = "on";
        const app = open("security");
        press(app.pageStack.currentPage, "limits");
        const page = topPage(app, "limitsPage");
        verify(row(page, "storage").detail.indexOf("6-digit PIN") > 0);
        verify(row(page, "remote").alert);
    }

    // What cannot be taken back is asked first; Cancel and Back do nothing.
    function test_android() {
        const app = open("android");
        const page = topPage(app, "androidPage");
        verify(row(page, "state").detail.indexOf("734") >= 0);
        press(page, "keep");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setStartAtLogin", false]);
        page.showMore();
        verify(page.menu.open);
        app.handleBack();
        verify(!page.menu.open);
        compare(app.pageStack.currentPage, page);
        const reset = page.more.find(i => i && i.name === "Reset Android");
        reset.act();
        verify(page.sheet.open);
        app.handleBack();
        verify(!page.sheet.open);
        reset.act();
        keyClick(Qt.Key_Return);
        verify(!AndroidApps.calls.some(c => c[0] === "resetAndroid"));
        reset.act();
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Return);
        verify(AndroidApps.calls.some(c => c[0] === "resetAndroid"));
        press(page, "google");
        const google = topPage(app, "googlePage");
        press(google, "push");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setGoogleServices", "push", false]);
    }

    function phones() {
        return [
            {
                tag: "q25",
                width: 720,
                height: 720,
                dpi: 280
            },
            {
                tag: "titan2",
                width: 1440,
                height: 1440,
                dpi: 420
            },
            {
                tag: "pixel7",
                width: 1080,
                height: 2400,
                dpi: 420
            }
        ];
    }

    function test_everyPhone_data() {
        return phones();
    }

    // The same rows at the size of each phone, at least a finger high.
    function test_everyPhone(data) {
        Security.hasQuickPIN = true;
        Security.dataEncryption = "pin";
        for (const name of ["", "security", "permissions", "android"]) {
            const app = start({
                width: data.width,
                height: data.height,
                dpi: data.dpi
            });
            if (name !== "")
                verify(app.openPage(name, PageStackAction.Immediate));
            tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.status === PageStatus.Active);
            const page = app.pageStack.currentPage;
            page.design.dpi = data.dpi;
            const list = rowsOf(app);
            tryVerify(() => list.currentItem !== null && list.height > 0);
            verify(list.currentItem.height >= 46 * page.u - 1, name);
            verify(findChild(page, "bar").height + list.height < data.height);
        }
    }
}
