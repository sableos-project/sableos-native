import QtQuick
import Shipwright.Pacific 1.0
import "ui"

// The browser's menu at the right edge, or with `tabs` what can be done to
// the tabs. It stands in for Marathon's PageMenu and TabsMenu: BrowserPage
// sets and reads `open`.
Item {
    id: menu

    property var front
    property bool tabs: false
    property bool open: false
    readonly property var web: front.tab ? front.tab.webView : null
    readonly property bool isWeb: web !== null && String(web.url).indexOf("http") === 0
    property bool bookmarked: false

    function hide() {
        open = false;
    }

    function item(icon, name, key) {
        return {
            icon: icon,
            name: name,
            key: key,
            act: () => front.act(key)
        };
    }

    function tabItems() {
        const many = front.browser.tabs.count > 1;
        return [item("add", qsTr("New tab"), "N"), item("private", qsTr("New private tab"), "P"), item("undo", qsTr("Reopen closed tab"), "U"), item("close", qsTr("Close tab"), "X"), many ? {
                icon: "delete",
                name: qsTr("Close all tabs"),
                act: () => front.closeAllTabs()
            } : null];
    }

    function pageItems() {
        return [item("add", qsTr("New tab"), "N"), item("private", qsTr("New private tab"), "P"), item("search", qsTr("Address"), "L"), isWeb ? item("refresh", qsTr("Reload"), "R") : null, web && web.canGoForward ? item("forward", qsTr("Forward"), "Y") : null, isWeb ? item("search", qsTr("Find in page"), "F") : null, isWeb ? item("open-book", qsTr("Reader"), "E") : null, isWeb ? item("bookmark", bookmarked ? qsTr("Remove bookmark") : qsTr("Add bookmark"), "D") : null, isWeb ? item("share", qsTr("Share"), "S") : null, isWeb ? item("lock", qsTr("About this site"), "G") : null, isWeb ? item("desktop", web.desktopMode ? qsTr("Phone version") : qsTr("Desktop version"), "V") : null, isWeb && Pacific.canAddToHomeScreen() ? item("home", qsTr("Add to home screen"), "") : null, item("favourite", qsTr("Bookmarks"), "K"), item("history", qsTr("History"), "H"), item("download", qsTr("Downloads"), "J"), isWeb ? item("keyboard", front.siteKeys ? qsTr("Keys for the browser") : qsTr("Keys for this page"), "") : null, item("settings", qsTr("Settings"), "")];
    }

    anchors.fill: parent
    visible: side.open
    z: 50

    onOpenChanged: {
        if (!open) {
            if (side.open)
                side.close();
            return;
        }
        if (isWeb)
            Pacific.checkBookmark(String(web.url));
        side.show("", tabs ? tabItems() : pageItems().map(i => i && i.key === "" ? Object.assign(i, {
                act: () => front.act(i.icon)
            }) : i));
    }

    Connections {
        target: Pacific

        function onBookmarkState(url, on) {
            if (menu.web && url === String(menu.web.url))
                menu.bookmarked = on;
        }
    }
    ScreenUnits {
        id: units

        across: menu.width
        down: menu.height
    }
    SideMenu {
        id: side

        u: units.u
        onOpenChanged: if (!open)
            menu.open = false
    }
}
