import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."
import "../Weather.js" as Weather

// Weather at the Zinwa Q25's app size, with a forecast of the test's own.
TestCase {
    id: suite

    name: "Weather"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots
    property string forecast
    property var asked: []

    Component {
        id: weatherApp

        WeatherApp {
            width: 720
            height: 604
            ticking: false
            placesStore: QtObject {
                property var value: "[]"
            }
            function refresh() {
                suite.asked.push("refresh");
            }
            function follow() {
                suite.asked.push("follow");
            }
            function search(text, done) {
                suite.asked.push(text);
                done([
                    {
                        name: "Austin",
                        region: "Texas, United States",
                        latitude: 30.2711,
                        longitude: -97.7437
                    }
                ]);
            }
        }
    }

    function initTestCase() {
        const file = new XMLHttpRequest();
        file.open("GET", Qt.resolvedUrl("forecast.json"), false);
        file.send();
        forecast = file.responseText;
        verify(forecast !== "");
    }

    function makeApp() {
        asked = [];
        const app = createTemporaryObject(weatherApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        app.take(forecast);
        app.status = "idle";
        app.now = app.forecast.current.time + 600;
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function said(page, name) {
        return findChild(page, name).text;
    }

    function onPage(app, name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function test_todayInBothUnits() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        compare(said(page, "temperature"), "6°");
        compare(said(page, "condition"), "Partly cloudy");
        compare(said(page, "feels"), "Feels like 3°. High 8°, low 2°.");
        verify(said(page, "outlook").indexOf("Rain from") === 0, said(page, "outlook"));
        app.fahrenheit = true;
        compare(said(page, "temperature"), "43°");
        app.fahrenheit = false;
        shot(app, "weather");
    }

    function test_hourByHour() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_Right);
        verify(page.hourly);
        const hours = findChild(page, "hours");
        compare(hours.count, 47);
        shot(app, "weather-hourly");
        keyClick(Qt.Key_Down);
        verify(hours.contentY > 0);
        keyClick(Qt.Key_Left);
        verify(!page.hourly);
    }

    function test_aPlaceIsFoundShownAndKept() {
        const app = makeApp();
        keyClick(Qt.Key_P);
        const page = onPage(app, "placesPage");
        page.forceActiveFocus();
        compare(page.rows.length, 1);
        for (const c of "austin")
            keyClick(c);
        // One question for the whole word.
        tryCompare(page, "found", asked.length ? page.found : [], 2000);
        tryVerify(() => page.rows.length === 1 && page.rows[0].name === "Austin");
        compare(asked.filter(a => a !== "refresh"), ["austin"]);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        onPage(app, "todayPage");
        compare(app.places.map(p => p.name), ["Austin"]);
        keyClick(Qt.Key_P);
        const again = onPage(app, "placesPage");
        again.forceActiveFocus();
        shot(app, "weather-places");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_D);
        compare(app.places.length, 0);
    }

    function test_aBrokenListOfPlacesIsEmpty() {
        const app = makeApp();
        app.placesStore.value = "nonsense";
        compare(app.places, []);
    }

    function test_noForecastSaysWhy() {
        const app = makeApp();
        app.take("");
        app.status = "no-location";
        verify(findChild(app.pageStack.currentPage, "empty").visible);
        app.take("{broken");
        compare(app.forecast, null);
    }

    function test_alerts() {
        const app = makeApp();
        keyClick(Qt.Key_A);
        const page = onPage(app, "alertsPage");
        page.ready = true;
        tryVerify(() => findChild(page, "morning").activeFocus);
        keyClick(Qt.Key_Return);
        compare(page.morning, "07:00");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(page.rain, true);
        shot(app, "weather-alerts");
    }
}
