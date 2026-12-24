import QtQuick
import QtTest
import Shipwright.Reef 1.0
import "../ui"

// Store with SableOS's pages at the Zinwa Q25's app size, by its keys.
TestCase {
    id: suite

    name: "SableStore"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    function makeApp() {
        Reef.reset();
        const component = Qt.createComponent(Qt.resolvedUrl("../ui/shipwright-reef.qml"));
        verify(component.status === Component.Ready, component.errorString());
        const app = createTemporaryObject(component, suite, {
            width: width,
            height: height
        });
        settle(app, "storePage");
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function settle(app, name) {
        tryVerify(() => app.pageStack.currentPage && app.pageStack.currentPage.objectName === name && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(400);
        grabImage(app).save(shots + "/store-" + name + ".png");
    }

    function focused(page, name) {
        const item = findChild(page, name);
        return item !== null && item.activeFocus;
    }

    function test_picksAreGroupedAndOpenByKeys() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        compare(page.rows.filter(r => r.heading).map(r => r.heading), ["Picked", "Good with a keyboard"]);
        keyClick(Qt.Key_Down);
        tryVerify(() => focused(page, "app-feeds"));
        compare(findChild(page, "app-feeds").trailing, "Update");
        shot(app, "picks");
        keyClick(Qt.Key_Down);
        verify(focused(page, "app-chess"));
        keyClick(Qt.Key_Return);
        compare(settle(app, "appPage").packageName, "chess");
        keyClick(Qt.Key_Escape);
        settle(app, "storePage");
        tryVerify(() => focused(page, "app-chess"));
        // Five apps are more than the four shown.
        compare(page.rows[page.rows.length - 1].kind, "collection");
    }

    function test_categoriesAndTheirApps() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_C);
        tryVerify(() => focused(page, "way-all"));
        shot(app, "categories");
        keyClick(Qt.Key_Down);
        verify(focused(page, "way-games"));
        keyClick(Qt.Key_Return);
        const list = settle(app, "browsePage");
        verify(Reef.asked.indexOf("browse category games") >= 0);
        tryVerify(() => focused(list, "app-chess"));
        keyClick(Qt.Key_B);
        tryVerify(() => focused(list, "app-scanner"));
    }

    function test_installedHasTheUpdatesFirst() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_I);
        compare(page.rows.map(r => r.heading || r.name), ["Updates", "feeds", "Up to date", "maps"]);
        tryVerify(() => focused(page, "app-feeds"));
        shot(app, "installed");
        keyClick(Qt.Key_U);
        compare(Reef.asked, ["updateAll "]);
        Reef.change("feeds", {
            installState: "installed"
        });
        compare(page.rows.map(r => r.heading || r.name), ["Up to date", "feeds", "maps"]);
        tryVerify(() => focused(page, "app-feeds"));
    }

    function test_search() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_S);
        "chess".split("").forEach(c => keyClick(c));
        compare(Reef.searchText, "chess");
        tryCompare(findChild(page, "results"), "count", 1);
        keyClick(Qt.Key_Return);
        tryVerify(() => focused(findChild(page, "results"), "app-chess"));
        shot(app, "search");
        keyClick(Qt.Key_Return);
        settle(app, "appPage");
        keyClick(Qt.Key_Escape);
        settle(app, "storePage");
        tryVerify(() => focused(findChild(page, "results"), "app-chess"));
        keyClick(Qt.Key_Escape);
        verify(!page.searching);
        keyClick(Qt.Key_S);
        "zz".split("").forEach(c => keyClick(c));
        tryVerify(() => findChild(page, "empty").visible);
    }

    function openApp(app, name) {
        app.pageStack.currentPage.openApp(name);
        return settle(app, "appPage");
    }

    function test_installing() {
        const app = makeApp();
        const page = openApp(app, "podcasts");
        compare(findChild(page, "facts").text, "Android, Free, 24 MB, Jan Lukas Gernert");
        compare(page.actions, ["install"]);
        compare(page.warnings, ["Relies on a service that isn't free software"]);
        shot(app, "app");
        keyClick(Qt.Key_Return);
        compare(Reef.asked, ["install podcasts"]);
        compare(findChild(page, "status").text, "Installing, 40%");
        compare(page.actions, ["cancel"]);
        shot(app, "installing");
        Reef.change("podcasts", {
            jobState: "",
            installState: "installed"
        });
        compare(page.actions, ["open"]);
        mouseClick(findChild(page, "do-open"));
        compare(Reef.asked, ["install podcasts", "open podcasts"]);
        Reef.change("podcasts", {
            jobState: "failed",
            jobError: "No space left"
        });
        compare(findChild(page, "status").text, "Couldn't finish: No space left");
    }

    function test_updatingAndWhatThePhoneCannotRun() {
        const app = makeApp();
        let page = openApp(app, "feeds");
        compare(page.actions, ["update", "open"]);
        verify(page.removable);
        keyClick(Qt.Key_U);
        compare(Reef.asked, ["update feeds"]);
        shot(app, "update");
        keyClick(Qt.Key_Escape);
        settle(app, "storePage");
        page = openApp(app, "scanner");
        compare(page.actions, []);
        compare(findChild(page, "status").text, "This phone can't run it");
        verify(!page.removable);
    }

    function test_backClosesTheMenuNotThePage() {
        const app = makeApp();
        const page = openApp(app, "feeds");
        keyClick(Qt.Key_Menu);
        verify(page.menu.open);
        compare(page.menu.items.map(i => i.name), ["Update", "Open", "Website", "Remove"]);
        keyClick(Qt.Key_Escape);
        verify(!page.menu.open);
        compare(app.pageStack.currentPage, page);
    }

    function test_settings() {
        const app = makeApp();
        keyClick(Qt.Key_O);
        const page = settle(app, "storeSettings");
        tryVerify(() => focused(page, "set-autoUpdate"));
        keyClick(Qt.Key_Return);
        verify(!Reef.settings.autoUpdate);
        verify(!findChild(page, "set-autoUpdate").on);
        shot(app, "settings");
        keyClick(Qt.Key_Down);
        verify(focused(page, "set-updateOnMetered"));
    }
}
