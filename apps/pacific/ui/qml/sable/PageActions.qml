import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Sailfish.Share 1.0
import Shipwright.Pacific 1.0
import "../js/logic.js" as Logic

// What the browser's keys and its menu do, by the key; what has no key goes by
// its icon.
Item {
    id: actions

    property var front
    readonly property var browser: front.browser
    readonly property var tab: front.tab
    readonly property var web: tab ? tab.webView : null
    readonly property string url: web ? String(web.url) : ""
    readonly property bool isWeb: url.indexOf("http") === 0

    readonly property var always: ({
            "A": () => front.openAddress(),
            "L": () => front.openAddress(),
            "N": () => browser.newTab(false),
            "P": () => browser.newTab(true),
            "W": () => front.showTabs(),
            "X": () => browser.close(browser.currentId, browser.privateMode),
            "U": reopen,
            "K": () => open("BookmarksPage.qml"),
            "H": () => open("HistoryPage.qml"),
            "J": () => open("DownloadsPage.qml"),
            "M": () => front.pageMenu.open = true,
            "Menu": () => front.pageMenu.open = true,
            "settings": () => open("SettingsPage.qml"),
            "Backspace": () => web && web.canGoBack ? web.goBack() : undefined,
            "Y": () => web && web.canGoForward ? web.goForward() : undefined,
            "Shift+Backspace": () => web && web.canGoForward ? web.goForward() : undefined
        })
    readonly property var forPage: ({
            "R": () => web.reload(),
            "F": () => front.find(),
            "E": read,
            "Space": () => scrollPage(false),
            "Shift+Space": () => scrollPage(true),
            "I": () => zoom(1),
            "O": () => zoom(-1),
            "T": () => tab.scrollToTop(),
            "B": () => web.runJavaScriptInWorld("(document.scrollingElement || document.body).scrollTo({ top: 1e9, behavior: 'smooth' })", "pacific"),
            "D": () => Pacific.toggleBookmark(url, web.title),
            "S": sharePage,
            "V": () => Pacific.setSiteSetting(url, "desktop", web.desktopMode ? "0" : "1", tab.isPrivate),
            "G": () => front.push("ProtectionPage.qml", {
                    browser: browser,
                    tab: tab
                }),
            "home": () => Pacific.addToHomeScreen(url, web.title),
            "keyboard": swapKeys
        })

    function act(key) {
        const does = always[key] || (isWeb || (tab && tab.readerMode) ? forPage[key] : undefined);
        if (does)
            does();
    }

    function open(name) {
        front.push(name);
    }

    function reopen() {
        if (browser.normalTabs.closedCount > 0)
            browser.reopenClosed();
    }

    function closeAllTabs() {
        const isPrivate = browser.privateMode;
        Remorse.popupAction(front, qsTr("Closed all tabs"), () => browser.closeAll(isPrivate));
    }

    function read() {
        if (front.readable || tab.readerMode)
            tab.toggleReader();
        else
            Notices.show(qsTr("This page has no article to read"));
    }

    function scrollPage(up) {
        // Constant script and isolated world; no user/site text is interpolated.
        const direction = up ? "-0.85" : "0.85";
        web.runJavaScriptInWorld("(document.scrollingElement || document.body).scrollBy({ top: " + direction + " * window.innerHeight, behavior: 'smooth' })", "pacific");
    }

    function zoom(way) {
        const to = Logic.zoomStep(web.zoomFactor, way);
        web.zoomFactor = to;
        Pacific.setSiteSetting(url, "zoom", Math.abs(to - 1) < 0.001 ? "" : String(to), tab.isPrivate);
        Notices.show(qsTr("%1%").arg(Math.round(to * 100)));
    }

    function swapKeys() {
        front.siteKeys = !front.siteKeys;
        Notices.show(front.siteKeys ? qsTr("Letters go to the page") : qsTr("Letters are the browser's keys"));
    }

    function sharePage() {
        share.resources = [
            {
                "data": url,
                "linkTitle": web.title,
                "type": "text/x-url"
            }
        ];
        share.title = web.title;
        share.trigger();
    }

    ShareAction {
        id: share

        mimeType: "text/x-url"
    }
}
