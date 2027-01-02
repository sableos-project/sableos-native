import QtQuick
import QtTest
import Shipwright.Pacific 1.0

// SableOS's bar, menu, tabs and keys, on the Q25's screen less its bars.
TestCase {
    id: testCase

    property string shots

    name: "SablePacific"
    when: windowShown
    visible: true
    width: 720
    height: 633

    function makeApp() {
        const component = Qt.createComponent(Qt.resolvedUrl("../ui/qml/shipwright-pacific.qml"));
        verify(component.status === Component.Ready, component.errorString());
        const app = createTemporaryObject(component, testCase, {
            width: width,
            height: height
        });
        tryVerify(() => Pacific.ready, 10000);
        tryVerify(() => !app.pageStack.busy && app.pageStack.depth >= 1, 5000);
        while (app.pageStack.depth > 1) {
            verify(app.handleBack());
            tryVerify(() => !app.pageStack.busy);
        }
        tryVerify(() => page(app).pageMenu && page(app).tabsMenu, 5000);
        const browser = page(app).browser;
        browser.closeAll(false);
        browser.newTab(false);
        return app;
    }

    function page(app) {
        return findChild(app, "browserPage");
    }

    function load(app, url) {
        const browser = page(app).browser;
        browser.navigate(url);
        tryVerify(() => browser.currentTab && String(browser.currentTab.webView.url) === url && !browser.currentTab.webView.loading, 5000);
    }

    function shot(app, name) {
        if (!shots)
            return;
        wait(400);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function shown(app, name) {
        return findChild(app, name).text;
    }

    function test_theBar() {
        const app = makeApp();
        const front = page(app);
        compare(shown(app, "sableSite"), "Search or address");
        load(app, "https://news.example/a");
        compare(shown(app, "sableTabCount"), "1");
        verify(shown(app, "sableSite") !== "Search or address");
        verify(!findChild(app, "sableBack").enabled);
        shot(app, "browser-page");
        load(app, "https://en.wikipedia.org/wiki/Sailfish_OS");
        mouseClick(findChild(app, "sableBack"));
        tryVerify(() => String(front.tab.webView.url) === "https://news.example/a");
        mouseClick(findChild(app, "sableAddress"));
        tryVerify(() => findChild(front, "addressSheet").shown);
        verify(app.handleBack());
        tryVerify(() => !findChild(front, "addressSheet").shown);
        mouseClick(findChild(app, "sableLock"));
        tryVerify(() => app.pageStack.depth === 2 && !app.pageStack.busy);
    }

    function test_theMenu() {
        const app = makeApp();
        const front = page(app);
        load(app, "https://news.example/a");
        mouseClick(findChild(app, "sableMore"));
        verify(front.pageMenu.open);
        shot(app, "browser-menu");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        verify(!front.pageMenu.open);
        verify(front.browser.privateMode);
        shot(app, "browser-private");
    }

    function test_keysOnAPage() {
        const app = makeApp();
        const front = page(app);
        const browser = front.browser;
        load(app, "https://news.example/a");
        front.siteKeys = false;
        keyClick(Qt.Key_I);
        fuzzyCompare(front.tab.webView.zoomFactor, 1.1, 0.001);
        keyClick(Qt.Key_O);
        fuzzyCompare(front.tab.webView.zoomFactor, 1, 0.001);
        keyClick(Qt.Key_F);
        verify(front.finding);
        shot(app, "browser-find");
        verify(app.handleBack());
        keyClick(Qt.Key_M);
        verify(front.pageMenu.open);
        keyClick(Qt.Key_M);
        verify(!front.pageMenu.open);
        keyClick(Qt.Key_N);
        compare(browser.tabs.count, 2);
        verify(front.showNewTab);
        shot(app, "browser-start");
        // On an empty tab a letter starts an address.
        keyClick(Qt.Key_N);
        tryVerify(() => findChild(front, "addressSheet").shown);
        verify(findChild(front, "addressField").text.startsWith("n"));
        wait(50);
        keyClick(Qt.Key_E);
        verify(findChild(front, "addressField").text.startsWith("ne"));
        shot(app, "browser-address");
        verify(app.handleBack());
        tryVerify(() => !findChild(front, "addressSheet").shown);
    }

    function test_sableAddressReloadAndPageNavigation() {
        const app = makeApp();
        const front = page(app);
        load(app, "https://news.example/a");
        front.siteKeys = false;
        const web = front.tab.webView;
        const before = web.calls.filter(c => c.name === "reload").length;
        keyClick(Qt.Key_R);
        tryCompare(web, "loading", false);
        compare(web.calls.filter(c => c.name === "reload").length, before + 1);
        keyClick(Qt.Key_Space);
        verify(web.calls.some(c => c.name === "runJavaScriptInWorld" && c.args[0].indexOf("scrollBy") >= 0 && c.args[0].indexOf("0.85") >= 0 && c.args[1] === "pacific"));
        keyClick(Qt.Key_Space, Qt.ShiftModifier);
        verify(web.calls.some(c => c.name === "runJavaScriptInWorld" && c.args[0].indexOf("-0.85") >= 0 && c.args[1] === "pacific"));
        load(app, "https://en.wikipedia.org/wiki/Sailfish_OS");
        keyClick(Qt.Key_Backspace);
        tryVerify(() => String(web.url) === "https://news.example/a");
        keyClick(Qt.Key_Backspace, Qt.ShiftModifier);
        tryVerify(() => String(web.url) === "https://en.wikipedia.org/wiki/Sailfish_OS");
        keyClick(Qt.Key_L);
        tryVerify(() => findChild(front, "addressSheet").shown);
        keyClick(Qt.Key_R);
        compare(web.calls.filter(c => c.name === "reload").length, before + 1);
    }

    function test_keysForThePage() {
        const app = makeApp();
        const front = page(app);
        load(app, "https://news.example/a");
        verify(front.siteKeys);
        keyClick(Qt.Key_N);
        compare(front.browser.tabs.count, 1);
        front.act("keyboard");
        keyClick(Qt.Key_N);
        compare(front.browser.tabs.count, 2);
    }

    function test_loadedSiteDoesNotTakeLetters() {
        const app = makeApp();
        const front = page(app);
        load(app, "https://news.example/a");
        verify(front.siteKeys);
        const web = front.tab.webView;
        const before = web.calls.filter(c => c.name === "reload").length;
        keyClick(Qt.Key_N);
        keyClick(Qt.Key_R);
        keyClick(Qt.Key_F);
        keyClick(Qt.Key_W);
        compare(front.browser.tabs.count, 1);
        compare(web.calls.filter(c => c.name === "reload").length, before);
        verify(!front.finding);
        compare(app.pageStack.currentPage, front);
        // A site's editor also wins when the user opted in to browser keys.
        front.siteKeys = false;
        web.editableFocused = true;
        keyClick(Qt.Key_N);
        compare(front.browser.tabs.count, 1);
        web.editableFocused = false;
        keyClick(Qt.Key_N);
        compare(front.browser.tabs.count, 2);
    }

    function test_theTabs() {
        const app = makeApp();
        const front = page(app);
        const browser = front.browser;
        load(app, "https://news.example/a");
        front.siteKeys = false;
        browser.open("https://en.wikipedia.org/wiki/Sailfish_OS", {
            newTab: true
        });
        browser.open("https://shop.example/basket", {
            newTab: true
        });
        tryVerify(() => !front.tab.webView.loading, 5000);
        keyClick(Qt.Key_W);
        tryVerify(() => app.pageStack.currentPage.objectName === "tabsPage" && !app.pageStack.busy, 5000);
        const tabs = app.pageStack.currentPage;
        const list = findChild(tabs, "tabsList");
        compare(list.count, 3);
        tryVerify(() => list.currentItem.activeFocus);
        compare(list.currentIndex, 2);
        shot(app, "browser-tabs");
        keyClick(Qt.Key_X);
        tryCompare(list, "count", 2);
        keyClick(Qt.Key_Right);
        verify(tabs.showPrivate);
        keyClick(Qt.Key_Left);
        verify(!tabs.showPrivate);
        keyClick(Qt.Key_T);
        keyClick(Qt.Key_Return);
        tryVerify(() => app.pageStack.currentPage === front);
        compare(String(front.tab.webView.url), "https://news.example/a");
    }
}
