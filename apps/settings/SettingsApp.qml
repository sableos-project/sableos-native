pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "SettingsLogic.js" as Logic
import "pages"
import "sable" as Sable
import "cover"

ApplicationWindow {
    id: app

    // SableOS: its own main page and the pages below; the rest are Marathon's.
    property bool sable: true
    readonly property var sablePages: ({
            "MainPage.qml": "HomePage.qml",
            "SecurityPage.qml": "SecurityPrivacyPage.qml",
            "PermissionsPage.qml": "AccessPage.qml",
            "AndroidPage.qml": "AndroidHomePage.qml",
            "CellularPage.qml": "MobilePage.qml",
            "WiFiPage.qml": "WifiPage.qml",
            "BluetoothPage.qml": "BluetoothPage.qml",
            "DisplayPage.qml": "DisplayPage.qml",
            "SoundPage.qml": "SoundPage.qml",
            "BatteryPage.qml": "BatteryPage.qml"
        })

    // A page of its own there.
    readonly property var sableRoutes: ({
            "backscreen": "BackScreenPage.qml"
        })

    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""

    // Opens the page for a route name ("wifi", "/about", "appmanager/<appId>"); false if there is none.
    // replace drops whatever was open above the main page, for links from outside the app.
    // fromLink: another app sent the person here, so Back from the page the
    // link landed on goes back to that app.
    // SableOS has no online updates yet: a link to them opens the version.
    function openPage(name, operation, replace, fromLink) {
        if (name.replace(/^\//, "") === "updates" && SettingsController.osVersion.startsWith("SableOS"))
            name = "about";
        const file = Logic.pageFile(name);
        if (file === "")
            return false;
        const own = sable ? sableRoutes[name.replace(/^\//, "").toLowerCase()] || sablePages[file] : "";
        const url = Qt.resolvedUrl(own ? "sable/" + own : "pages/" + file);
        const arg = Logic.routeArgument(name);
        const row = Logic.pageRow(name);
        const props = arg !== "" ? {
            focusAppId: arg
        } : row !== "" ? {
            focusRow: row
        } : {};
        const main = replace ? pageStack.find(p => p.objectName === "mainPage") : null;
        // replaceAbove throws when nothing is above the main page.
        let page;
        if (main && pageStack.currentPage !== main)
            page = pageStack.replaceAbove(main, url, props, operation);
        else
            page = pageStack.push(url, props, operation);
        linkPage = fromLink ? page : null;
        linkHasTarget = !!fromLink && arg !== "";
        return true;
    }

    // A link from another app. Wi-Fi with params.code (a WIFI: join code,
    // as the camera reads one) also offers to join that network.
    function openLink(name, params, operation) {
        if (name === "wifi" && params && params.code)
            SettingsController.showWifiCode(String(params.code));
        return openPage(name, operation, true, true);
    }

    // The page a link from another app opened, and whether it opens one more
    // page itself (appmanager/<app>, androidaccess/<kind>/<app>).
    property var linkPage: null
    property bool linkHasTarget: false

    // As Marathon.Silica's ApplicationWindow, plus the way back to a linking app.
    function handleBack() {
        const page = pageStack.currentPage;
        const menu = page ? _openMenu(page) : null;
        if (menu) {
            menu.close();
            return true;
        }
        if (page && typeof page.closeOver === "function" && page.closeOver())
            return true;
        if (linkPage && (page === linkPage || (linkHasTarget && pageStack.previousPage(page) === linkPage))) {
            linkPage = null;
            const main = pageStack.find(p => p.objectName === "mainPage");
            if (main && page !== main)
                pageStack.pop(main, PageStackAction.Immediate);
            minimizeRequested();
            return true;
        }
        if (pageStack.depth > 1) {
            pageStack.pop();
            return true;
        }
        minimizeRequested();
        return true;
    }

    onApplicationActiveChanged: {
        if (!applicationActive)
            linkPage = null;
    }

    function toggleWifi() {
        Network.toggleWifi();
    }

    function toggleBluetooth() {
        Bluetooth.enabled = !Bluetooth.enabled;
    }

    appId: "settings"
    Component.onCompleted: {
        if (route !== "")
            openLink(route, Logic.routeParams(routeParams), PageStackAction.Immediate);
    }

    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId === app.appId) {
                app.activate();
                app.openLink(route, params);
            }
        }
        function onSettingsNavigationRequested(page, subpage, params) {
            app.activate();
            app.openPage(page, undefined, true, true);
        }
    }

    SettingsActions {
        app: app
    }

    cover: Component {
        SettingsCover {
            onWifiToggled: app.toggleWifi()
            onBluetoothToggled: app.toggleBluetooth()
        }
    }

    initialPage: sable ? sableMain : marathonMain

    Component {
        id: marathonMain

        MainPage {
            objectName: "mainPage"
            app: app
        }
    }
    Component {
        id: sableMain

        Sable.HomePage {
            objectName: "mainPage"
            app: app
        }
    }
}
