import QtQuick
import QtTest
import Marathon.Platform 1.0
import ".."
import "../Heading.js" as Heading

// Compass at the Zinwa Q25's app size, with headings of the test's own.
TestCase {
    id: suite

    name: "Compass"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    Component {
        id: compassApp

        CompassApp {
            width: 720
            height: 604
            allowed: true
            trueNorth: QtObject {
                property var value: false
            }
            function findNorth() {
            }
        }
    }

    function makeApp() {
        const app = createTemporaryObject(compassApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        // Nothing answers here; the shell's part is played below.
        tryCompare(app, "available", false);
        app.available = true;
        app.calibrated = true;
        app.magnetic = 312;
        app.up = {
            x: 0.12,
            y: 0.66,
            z: 0.74
        };
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function said(page, name) {
        return findChild(page, name).text;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(400);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function test_headingInDegreesAndWords() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        compare(said(page, "degrees"), "312°");
        compare(said(page, "word"), "Northwest");
        compare(said(page, "status"), "Magnetic north");
        shot(app, "compass");
        app.magnetic = 359.7;
        compare(said(page, "degrees"), "0°");
        compare(said(page, "word"), "North");
        app.magnetic = -1;
        compare(said(page, "degrees"), "–");
        app.available = false;
        compare(said(page, "status"), "This phone gives no compass reading.");
    }

    function test_trueNorthAddsTheDeclination() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_T);
        compare(app.trueNorth.value, true);
        compare(said(page, "degrees"), "312°");
        app.declination = -12.4;
        compare(said(page, "degrees"), "300°");
        compare(said(page, "status"), "True north");
        keyClick(Qt.Key_T);
        compare(said(page, "degrees"), "312°");
    }

    function test_holdKeepsTheReading() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_H);
        app.magnetic = 20;
        compare(said(page, "degrees"), "312°");
        keyClick(Qt.Key_H);
        compare(said(page, "degrees"), "20°");
    }

    function test_dialTurnsTheShortWay() {
        compare(Heading.near(350, 10), 370);
        compare(Heading.near(10, 350), -10);
        compare(Heading.near(730, 20), 740);
    }

    function test_dialStaysLevel() {
        compare(Heading.lean({
            x: 0,
            y: 0,
            z: 1
        }).angle, 0);
        const half = Heading.lean({
            x: 0,
            y: 1,
            z: 1
        });
        fuzzyCompare(half.angle, 45, 0.01);
        compare([half.x, half.y], [0, 1]);
        // Upright it would be edge on; it stops while it can be read.
        compare(Heading.lean({
            x: 0,
            y: 1,
            z: 0
        }).angle, 62);
    }

    function test_calibratePageSaysWhenItIsDone() {
        const app = makeApp();
        app.calibrated = false;
        verify(said(app.pageStack.currentPage, "status").indexOf("press C") > 0);
        keyClick(Qt.Key_C);
        tryVerify(() => app.pageStack.currentPage.objectName === "calibratePage" && !app.pageStack.busy);
        compare(said(app.pageStack.currentPage, "calibrateTitle"), "Move the phone in a figure 8");
        shot(app, "compass-calibrate");
        app.calibrated = true;
        compare(said(app.pageStack.currentPage, "calibrateTitle"), "Calibrated");
    }
}
