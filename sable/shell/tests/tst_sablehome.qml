pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"
import "../../../shell/qml/core"
import Keel 1.0

TestCase {
    id: tc

    name: "SableHome"
    when: windowShown

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        MarathonPageView {
            id: pages

            y: Constants.statusBarHeight
            width: 720
            height: 720 - Constants.statusBarHeight - Constants.safeAreaBottom
        }

        SableDock {
            id: dock

            anchors.left: pages.left
            anchors.right: pages.right
            anchors.bottom: pages.bottom
            currentPage: pages.currentPage
            totalPages: pages.pageCount
        }

        MarathonNavBar {
            id: nav

            anchors.bottom: parent.bottom
            width: 720
            peekEnabled: true
        }
    }

    QtObject {
        id: fakeService

        property color baseColor: "#a04010"
        property bool light: true
        property string wallpaperUrl: "file:///wallpaper.jpg"
        property real pixelRatio: 0.875
        property var published: null

        signal seedChanged

        function publish(map) {
            published = map;
        }
    }

    AmbienceController {
        id: ambience

        service: fakeService
    }

    SignalSpy {
        id: peekStarted
        target: nav
        signalName: "peekStarted"
    }
    SignalSpy {
        id: peekMoved
        target: nav
        signalName: "peekMoved"
    }
    SignalSpy {
        id: peekEnded
        target: nav
        signalName: "peekEnded"
    }
    SignalSpy {
        id: swipeRight
        target: nav
        signalName: "swipeRight"
    }
    SignalSpy {
        id: swipeBack
        target: nav
        signalName: "swipeBack"
    }
    SignalSpy {
        id: shortUp
        target: nav
        signalName: "shortSwipeUp"
    }
    SignalSpy {
        id: longUp
        target: nav
        signalName: "longSwipeUp"
    }
    SignalSpy {
        id: minimize
        target: nav
        signalName: "minimizeApp"
    }
    SignalSpy {
        id: pageAsked
        target: dock
        signalName: "pageNavigationRequested"
    }
    SignalSpy {
        id: launched
        target: dock
        signalName: "appLaunched"
    }
    SignalSpy {
        id: callPressed
        target: dock
        signalName: "callPressed"
    }
    SignalSpy {
        id: endPressed
        target: dock
        signalName: "endPressed"
    }

    function init() {
        Tasks.clear();
        NotificationService.notifications = [];
        nav.isAppOpen = false;
        nav.peekEnabled = true;
        WeatherClient.forecast = ({});
        for (const spy of [peekStarted, peekMoved, peekEnded, swipeRight, swipeBack, shortUp, longUp, minimize, pageAsked, launched, callPressed, endPressed])
            spy.clear();
    }

    function openApps(count) {
        for (let i = 0; i < count; ++i)
            Tasks.append({
                taskId: "task" + i,
                appId: "app" + i,
                title: "App " + i,
                icon: "",
                type: "marathon",
                surfaceId: -1
            });
    }

    // Through points [dx, dy] from the pill, up being negative.
    function drag(points) {
        const x = nav.width / 2;
        const y = nav.height / 2;
        let at = [0, 0];
        mousePress(nav, x, y);
        for (const to of points) {
            for (let i = 1; i <= 10; ++i)
                mouseMove(nav, x + at[0] + (to[0] - at[0]) * i / 10, y + at[1] + (to[1] - at[1]) * i / 10, 16);
            at = to;
        }
        mouseRelease(nav, x + at[0], y + at[1]);
    }

    function test_rightPullsTheHubIn_data() {
        return [
            {
                tag: "from an app",
                app: true
            },
            {
                tag: "from home",
                app: false
            }
        ];
    }
    function test_rightPullsTheHubIn(data) {
        nav.isAppOpen = data.app;
        drag([[200, 0]]);
        compare(peekStarted.count, 1);
        compare(peekEnded.count, 1);
        verify(peekMoved.signalArguments[peekMoved.count - 1][0] > 120);
        compare(swipeRight.count, 0);
        compare(swipeBack.count, 0);
    }

    function test_upThenRightPullsTheHubIn() {
        nav.isAppOpen = true;
        drag([[0, -200], [180, -200]]);
        compare(peekStarted.count, 1);
        compare(peekEnded.count, 1);
        compare(minimize.count + longUp.count + shortUp.count, 0);
        compare(nav.gestureProgress, 0, "the app is full size again");
    }

    // Sliding back lets go of the Hub: no Back, no Frames.
    function test_slidingBackOnlyEndsThePeek() {
        nav.isAppOpen = true;
        drag([[200, 0], [-60, 0]]);
        compare(peekStarted.count, 1);
        compare(peekEnded.count, 1);
        compare(swipeBack.count, 0);
        verify(peekMoved.signalArguments[peekMoved.count - 1][0] < 0);
    }

    // A right thumb's swipe up leans right, and is still Frames.
    function test_aLeaningSwipeUpIsNotAPeek() {
        nav.isAppOpen = true;
        drag([[130, -170], [190, -260]]);
        compare(peekStarted.count, 0);
        compare(minimize.count + longUp.count, 1);
    }

    function test_leftIsBack() {
        nav.isAppOpen = true;
        drag([[-300, 0]]);
        compare(swipeBack.count, 1);
        compare(peekStarted.count, 0);
    }

    function test_noPeekWhereItIsOff() {
        nav.peekEnabled = false;
        drag([[200, 0]]);
        compare(peekStarted.count, 0);
        compare(swipeRight.count, 1);
    }

    function test_theBarIsThePillAlone() {
        verify(!findChild(nav, "searchButton").visible);
        verify(!findChild(nav, "keyboardButton").visible);
        verify(findChild(nav, "navPill").visible);
    }

    function test_homeIsFramesOnceAnAppIsOpen() {
        compare(SableLook.homePage(0), SableLook.appsPage);
        compare(SableLook.homePage(3), SableLook.framesPage);
    }

    function test_theDockSwitchesPages() {
        for (const [name, page] of [["dockHub", -2], ["dockFrames", -1], ["dockApps0", 0]]) {
            pageAsked.clear();
            mouseClick(findChild(dock, name));
            compare(pageAsked.count, 1, name);
            compare(pageAsked.signalArguments[0][0], page);
        }
        mouseClick(findChild(dock, "dockCamera"));
        compare(launched.signalArguments[0][0].id, "camera");
        UIStore.searchOpen = false;
        mouseClick(findChild(dock, "dockSearch"));
        verify(UIStore.searchOpen);
        UIStore.searchOpen = false;
    }

    function test_theDockCallsAndHangsUpWhereNoKeyDoes() {
        const call = findChild(dock, "dockCall");
        const end = findChild(dock, "dockEnd");
        const home = findChild(dock, "dockFrames");
        const camera = findChild(dock, "dockCamera");
        verify(!call.visible && !end.visible);
        dock.callButtons = true;
        tryCompare(home, "x", 2 * call.width);
        compare(call.x, call.width, "between the Hub and home");
        fuzzyCompare(end.x + end.width, camera.x, 0.5);
        fuzzyCompare(camera.x + camera.width, dock.width, 0.5);
        mouseClick(call);
        compare([callPressed.count, endPressed.count], [1, 0]);
        mouseClick(end);
        compare([callPressed.count, endPressed.count], [1, 1]);
        compare(end.name, "Running apps");
        Modem.callState = "active";
        compare(end.name, "End call");
        Modem.callState = "idle";
        dock.callButtons = false;
    }

    function test_theDockLightsThePageOnScreen() {
        for (const [page, name] of [[-2, "dockHub"], [-1, "dockFrames"], [0, "dockApps0"]]) {
            pages.navigateToPage(page);
            tryCompare(pages, "currentPage", page);
            for (const other of ["dockHub", "dockFrames", "dockApps0"])
                compare(findChild(dock, other).selected, other === name, other);
        }
    }

    // Two numbers that follow the page, and dots for the other pages.
    function test_moreThanTwoPagesShowAsDots() {
        const row = createTemporaryQmlObject("import MarathonOS.Shell; SableDock { width: 720 }", tc);
        const earlier = findChild(row, "dockEarlier");
        const later = findChild(row, "dockLater");
        row.totalPages = 2;
        compare([earlier.width, later.width], [0, 0]);
        row.totalPages = 5;
        for (const [page, before, first, after] of [[-1, 0, 0, 3], [1, 0, 0, 3], [2, 1, 1, 2], [4, 3, 3, 0], [3, 3, 3, 0], [2, 2, 2, 1], [-2, 0, 0, 3]]) {
            row.currentPage = page;
            compare([earlier.hidden, row.firstNumber, later.hidden], [before, first, after], "page " + page);
            if (page >= 0)
                verify(findChild(row, "dockApps" + page).selected);
        }
        compare(later.nearest, 2);
        row.totalPages = 1;
        compare([row.firstNumber, later.hidden], [0, 0]);
    }

    function test_theHubIconCarriesASplatForNewNotifications() {
        verify(!findChild(dock, "hubSplat").visible);
        NotificationService.notifications = [
            {
                appId: "messages",
                read: false
            }
        ];
        verify(findChild(dock, "hubSplat").visible);
    }

    function test_framesShowTheDateAndSquareCards() {
        openApps(3);
        WeatherClient.forecast = WeatherClient.sample();
        pages.navigateToPage(-1);
        const grid = findChild(pages, "taskGrid");
        tryCompare(grid, "count", 3);
        const date = findChild(pages, "homeDate");
        verify(date.visible);
        verify(findChild(date.parent, "homeProfile").visible);
        compare(date.text, Qt.formatDate(new Date(), "dddd, MMMM d"));
        verify(findChild(pages, "homeWeather").text.length > 0);
        verify(grid.y >= date.parent.y + date.parent.height, "the cards start under the date");
        let edge = null;
        tryVerify(() => (edge = findChild(grid, "cardEdge")) !== null);
        verify(edge.visible);
        compare(edge.radius, 0);
    }

    function test_withoutAForecastThereIsNoWeather() {
        openApps(1);
        pages.navigateToPage(-1);
        verify(!findChild(pages, "homeWeather").visible);
    }

    function test_sixAppsAcrossOnTheQ25() {
        compare(SableLook.gridColumns, 6);
        verify(SableLook.gridRows >= 3);
    }

    // Every glyph it names is in the font's table.
    function test_marathonsAppsHaveLineIcons() {
        const icon = createTemporaryQmlObject("import MarathonOS.Shell; GlyphIcon {}", tc);
        for (const id of ["phone", "messages", "email", "calendar", "notes", "clock", "shipwright-pacific", "camera", "gallery", "music", "radio", "maps", "files", "calculator", "shoal-pilot", "shipwright-reef", "settings", "terminal"]) {
            icon.name = SableLook.glyph(id);
            verify(icon.text !== "", id);
        }
        compare(icon.font.family, SableLook.iconFont);
        verify(SableLook.iconFont !== "");
        compare(SableLook.glyph("deckard.org.example"), "");
    }

    // An app opening, its card and its search result name its icon's file.
    function test_theIconFileOfASystemAppGivesItsLineIcon() {
        const icon = createTemporaryQmlObject("import MarathonOS.Shell; MAppIcon {}", tc);
        icon.source = "/usr/share/marathon-apps/shipwright-pacific/icons/shipwright-pacific.svg";
        compare(icon.shown, "globe");
        verify(!icon.isImage);
        icon.source = "/usr/share/icons/hicolor/scalable/apps/other.svg";
        compare(icon.shown, icon.source);
        verify(icon.isImage);
        icon.source = "";
        compare(icon.shown, "");
        const notice = createTemporaryQmlObject("import MarathonOS.Shell; NotificationIcon {}", tc);
        notice.source = "marathon-mark";
        verify(!notice.isMark && notice.isGlyph);
        compare(notice.glyph, "device-mobile");
    }

    function test_theLookIgnoresTheWallpaper() {
        fakeService.seedChanged();
        const map = fakeService.published;
        compare(map["/desktop/jolla/theme/color/highlight"], "#2e9bd6");
        compare(map["/desktop/jolla/theme/color_scheme"], "lightondark");
        compare(map["/desktop/jolla/theme/wallpaper"], "");
    }
}
