import QtQuick
import QtTest
import Marathon.Platform 1.0
import ".."
import "../Heading.js" as Heading
import "../Level.js" as Level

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

    function test_aSpiritLevel() {
        const app = makeApp();
        keyClick(Qt.Key_L);
        tryVerify(() => app.pageStack.currentPage.objectName === "levelPage" && !app.pageStack.busy);
        const page = app.pageStack.currentPage;
        app.up = {
            x: 0,
            y: 0,
            z: 1
        };
        verify(page.flat && page.level);
        compare(said(page, "both"), "Level");
        // Its right side five degrees up: the bubble goes there.
        const five = 5 * Math.PI / 180;
        app.up = {
            x: -Math.sin(five),
            y: 0,
            z: Math.cos(five)
        };
        compare(said(page, "off"), "5.0°");
        compare(said(page, "both"), "5.0° across, 0.0° along");
        tryVerify(() => page.bubbleX > 0.3);
        shot(app, "level-flat");
        keyClick(Qt.Key_Z);
        verify(page.level && page.zeroed);
        keyClick(Qt.Key_Z);
        verify(!page.level && !page.zeroed);

        // On an edge, any of the four.
        app.up = {
            x: Math.cos(five),
            y: Math.sin(five),
            z: 0
        };
        verify(!page.flat);
        compare(said(page, "off"), "5.0°");
        shot(app, "level-edge");
        keyClick(Qt.Key_H);
        app.up = {
            x: 0,
            y: 1,
            z: 0
        };
        compare(said(page, "off"), "5.0°");
        keyClick(Qt.Key_H);
        verify(page.level);
        compare(Level.shown(-0.01), "0.0°");
    }

    function test_dialTurnsTheShortWay() {
        compare(Heading.near(350, 10), 370);
        compare(Heading.near(10, 350), -10);
        compare(Heading.near(730, 20), 740);
    }

    function test_dialIsSolid_data() {
        return [
            {
                tag: "flat",
                up: [0, 0, 1]
            },
            {
                tag: "in the hand",
                up: [0, 0.6, 0.8]
            },
            {
                tag: "top down",
                up: [0, -0.35, 0.94]
            },
            {
                tag: "upright",
                up: [0, 1, 0]
            },
            {
                tag: "on its side",
                up: [0.8, 0, 0.6]
            },
            {
                tag: "face down",
                up: [0, 0, -1]
            }
        ];
    }

    // It floats: further over the further the phone is raised, and never from
    // straight above, where it is only a circle.
    function test_dialIsSolid(data) {
        const app = makeApp();
        app.up = {
            x: data.up[0],
            y: data.up[1],
            z: data.up[2]
        };
        const lean = findChild(app.pageStack.currentPage, "dial").lean;
        const raised = Math.acos(Math.min(1, Math.abs(data.up[2]))) * 2 / Math.PI;
        fuzzyCompare(lean.angle, 32 + 42 * raised, 1);
        verify(lean.y > 0.75);
        compare(Math.sign(lean.x), Math.sign(data.up[0]));
        shot(app, "solid-" + data.tag.replace(/ /g, "-"));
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
