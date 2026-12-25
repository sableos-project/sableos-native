import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell

TestCase {
    id: tc

    name: "SableSystemMenu"
    when: windowShown

    // A folder for a picture; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "#334455"

        MouseArea {
            id: under

            property int taps: 0

            anchors.fill: parent
            onClicked: taps++
        }
        SableSystemMenu {
            id: menu

            anchors.fill: parent
        }
        SablePrivacyScreen {
            id: shade

            anchors.fill: parent
        }
    }

    SignalSpy {
        id: chosen
        target: menu
        signalName: "chosen"
    }

    function init() {
        shade.on = false;
        shade.locked = false;
        ClipboardManagerCpp.incognito = false;
        PilotClient.available = true;
        menu.appOpen = true;
        menu.close();
        chosen.clear();
        win.requestActivate();
        tryVerify(() => win.active);
        waitForRendering(win.contentItem, 500);
    }

    function test_theTrackpadAndLettersChoose() {
        menu.show();
        const list = findChild(menu, "systemMenuList");
        compare(list.count, 9);
        verify(list.contentHeight <= list.height + 1, "all fit on the Q25");
        if (shots !== "") {
            wait(200);
            grabImage(win.contentItem).save(shots + "/systemmenu.png");
        }
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(chosen.signalArguments[0][0], "assistant");
        verify(!menu.open);
        menu.show();
        keyClick("q");
        compare(chosen.signalArguments[1][0], "quicksettings");
        menu.show();
        keyClick(Qt.Key_Escape);
        verify(!menu.open);
        compare(chosen.count, 2);
    }

    // Two lines of one letter would leave the second out of reach.
    function test_everyLetterIsOneLines() {
        const letters = menu.entries.map(e => e.name.charAt(0).toLowerCase());
        compare(new Set(letters).size, letters.length, letters.join());
    }

    function test_withNoAppItsLinesAreGone() {
        menu.appOpen = false;
        compare(menu.entries.map(e => e.id).indexOf("close"), -1);
        compare(menu.entries.length, 7);
    }

    function test_glyphsAreInTheFont() {
        const icon = createTemporaryQmlObject("import MarathonOS.Shell; GlyphIcon {}", tc);
        for (const name of menu.entries.map(e => e.glyph).concat("arrows-down-up")) {
            icon.name = name;
            verify(icon.text !== "", name);
        }
    }

    function test_thePrivacyScreenLeavesABandAndLetsTouchesThrough() {
        shade.at = 200;
        shade.on = true;
        verify(shade.visible);
        const above = findChild(shade, "above");
        const below = findChild(shade, "below");
        compare(above.height, 200);
        compare(below.y, 200 + shade.band);
        if (shots !== "") {
            wait(200);
            grabImage(win.contentItem).save(shots + "/privacy.png");
        }
        const taps = under.taps;
        mouseClick(win.contentItem, 100, 50);
        mouseClick(win.contentItem, 100, 250);
        compare(under.taps, taps + 2);
        const grip = findChild(shade, "grip");
        mouseDrag(grip, 20, 5, 0, 120);
        verify(shade.at > 280, shade.at);
        shade.locked = true;
        verify(!shade.visible);
    }
}
