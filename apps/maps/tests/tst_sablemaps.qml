import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import ".."

// SableOS's Maps, on a square screen and a tall one.
TestCase {
    id: suite

    name: "SableMaps"
    when: windowShown
    visible: true
    width: 720
    height: 1200

    // A folder for pictures; none unless asked for.
    property string shots

    readonly property var place: ({
            name: "Tower Bridge",
            address: "Tower Bridge, London, UK",
            lat: 10.002,
            lon: 1,
            type: "bridge"
        })
    readonly property var maneuvers: [
        {
            type: 1,
            beginShapeIndex: 0,
            instruction: "Head north.",
            length: 0.111,
            time: 20
        },
        {
            type: 10,
            beginShapeIndex: 1,
            instruction: "Turn right onto High Street.",
            length: 0.111,
            time: 20,
            streetNames: ["High Street"]
        },
        {
            type: 4,
            beginShapeIndex: 2,
            instruction: "You have arrived.",
            length: 0,
            time: 0
        }
    ]
    readonly property string geojson: JSON.stringify({
        type: "LineString",
        coordinates: [[1, 10], [1, 10.001], [1, 10.002]]
    })

    Component {
        id: maps

        MapsApp {
            width: 720
            mapSource: Qt.resolvedUrl("MapStub.qml")
            recentStore: QtObject {
                property var value: "[]"
            }
            lastFixStore: QtObject {
                property var value: ""
            }
            activeRouteStore: QtObject {
                property var value: ""
            }
        }
    }

    function init() {
        Location.reset();
        Permissions.reset();
        Lifecycle.held = 0;
        Sensors.reset();
    }

    function makeApp(height) {
        const app = createTemporaryObject(maps, suite, {
            height: height || 720
        });
        tryVerify(() => app.map !== null);
        app.map.ready();
        settle(app);
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function settle(app) {
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.status === PageStatus.Active, 10000);
        wait(0);
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/maps-" + name + ".png");
    }

    function text(app, name) {
        return findChild(app.pageStack.currentPage, name).text;
    }

    function told(app, call) {
        return app.map.calls.some(c => c.indexOf(call) > 0);
    }

    function routed(app) {
        app.router.routing = false;
        app.router.routeReady(geojson, maneuvers, 40, 222, {
            minLat: 10,
            minLon: 1,
            maxLat: 10.002,
            maxLon: 1
        });
        settle(app);
    }

    function test_aLetterSearches() {
        const app = makeApp();
        let asked = "";
        app.fetch = (url, done) => {
            asked = url;
            done(200, JSON.stringify([
                {
                    display_name: "Tower Bridge, London, UK",
                    lat: "10.002",
                    lon: "1",
                    type: "bridge"
                }
            ]));
        };
        shot(app, "map");
        keyClick(Qt.Key_T);
        settle(app);
        const page = app.pageStack.currentPage;
        compare(page.objectName, "searchPage");
        const field = findChild(page, "search");
        tryCompare(field, "activeFocus", true);
        compare(field.text, "t");
        keyClick(Qt.Key_O);
        compare(asked, "", "not for a letter or two");
        keyClick(Qt.Key_W);
        tryVerify(() => app.searchResults.length === 1, 5000);
        verify(asked.indexOf("q=tow&") > 0);
        verify(field.activeFocus, "the results leave the typing be");
        shot(app, "search");
        keyClick(Qt.Key_Return);
        tryVerify(() => !field.activeFocus);
        keyClick(Qt.Key_Return);
        settle(app);
        compare(app.pageStack.depth, 1);
        compare(app.selectedPlace.name, "Tower Bridge");
        compare(text(app, "navInstruction"), "Tower Bridge");
        verify(findChild(app.pageStack.currentPage, "mapCard").visible);
        shot(app, "place");
        keyClick(Qt.Key_T);
        compare(app.pageStack.depth, 1, "letters are keys now");
        app.handleBack();
        compare(app.selectedPlace, null);
    }

    function test_searchThatFails() {
        const app = makeApp();
        app.fetch = (url, done) => done(0, "");
        app.showSearch("nowhere");
        settle(app);
        const page = app.pageStack.currentPage;
        verify(page.failed);
        const empty = findChild(page, "empty");
        verify(empty.visible);
        compare(empty.title, "Search didn't work");
        app.fetch = (url, done) => done(200, "[]");
        waitForRendering(page);
        mouseClick(findChild(page, "titleIcon"));
        compare(empty.title, "No places found");
    }

    function test_theMapsKeys() {
        const app = makeApp();
        Location.moveTo(10, 1);
        keyClick(Qt.Key_Right);
        verify(told(app, "panBy("));
        keyClick(Qt.Key_Plus);
        verify(told(app, "zoomBy(1)"));
        keyClick(Qt.Key_Space);
        verify(told(app, "setCenter(10,1,15)"));
        keyClick(Qt.Key_Menu);
        const menu = app.pageStack.currentPage.menu;
        verify(menu.open);
        compare(menu.items.map(i => i.name), ["Search", "My place", "Closer", "Farther"]);
        app.handleBack();
        verify(!menu.open);
    }

    function test_route_data() {
        return [
            {
                tag: "square",
                height: 720
            },
            {
                tag: "tall",
                height: 1200
            }
        ];
    }

    function test_route(data) {
        const app = makeApp(data.height);
        Location.moveTo(10, 1);
        app.selectPlace(place);
        keyClick(Qt.Key_Return);
        compare(app.router.requests.length, 1);
        routed(app);
        const map = app.pageStack.currentPage;
        compare(map.objectName, "mapPage", "the way is shown on the map");
        compare(text(app, "cardTitle"), "1 min");
        compare(text(app, "cardDetail"), "220 m via High Street");
        shot(app, "route-" + data.tag);
        keyClick(Qt.Key_S);
        settle(app);
        compare(app.pageStack.currentPage.objectName, "routePage");
        compare(findChild(app.pageStack.currentPage, "maneuverView").count, 3);
        shot(app, "steps-" + data.tag);
        keyClick(Qt.Key_2);
        compare(app.currentMode, "pedestrian");
        compare(app.router.requests.length, 2);
        routed(app);
        compare(app.pageStack.currentPage.objectName, "routePage", "another way of going stays on the steps");
        keyClick(Qt.Key_G);
        settle(app);
        compare(app.pageStack.currentPage, map);
        compare(app.routingMode, "active");
        compare(text(app, "navInstruction"), "Turn right onto High Street.");
        compare(text(app, "navDistance"), "110 m");
        const top = findChild(map, "mapTop");
        const card = findChild(map, "mapCard");
        verify(top.y + top.height < card.y);
        shot(app, "driving-" + data.tag);
        const muted = app.voice.muted;
        keyClick(Qt.Key_V);
        compare(app.voice.muted, !muted);
        Location.moveTo(10.001, 1);
        Location.moveTo(10.002, 1);
        verify(app.arrived);
        compare(text(app, "cardTitle"), "You've arrived at Tower Bridge");
        shot(app, "arrived-" + data.tag);
        keyClick(Qt.Key_Return);
        compare(app.routingMode, "idle");
        compare(Lifecycle.held, 0);
    }

    function test_placePage() {
        const app = makeApp();
        app.selectPlace(place);
        keyClick(Qt.Key_I);
        settle(app);
        compare(app.pageStack.currentPage.objectName, "placePage");
        shot(app, "details");
        tryVerify(() => findChild(app.pageStack.currentPage, "row-directions").activeFocus);
        for (let i = 0; i < 3; i++)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(Clipboard.text, "10.00200, 1.00000");
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return);
        compare(Clipboard.text, place.address);
    }

    function test_noFixAsksWhereToStart() {
        const app = makeApp();
        app.selectPlace(place);
        keyClick(Qt.Key_D);
        verify(app.awaitingStartPoint);
        compare(app.pageStack.currentPage.scene, "start");
        shot(app, "start");
        app.map.clicked(9, 1);
        compare(app.router.requests[0].from, [9, 1]);
    }

    function test_aMapThatFails() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        app.map.failed("Style failed to load");
        verify(findChild(page, "mapError").visible);
        mouseClick(findChild(page, "retryMap"));
        compare(app.map.reloads, 1);
        app.map.failed("Failed to initialize WebGL");
        verify(!findChild(page, "retryMap").enabled);
        keyClick(Qt.Key_L);
        settle(app);
        compare(app.pageStack.currentPage.objectName, "searchPage", "search still works");
    }
}
