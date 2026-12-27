import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// The power menu at the Q25's size (SablePower.qml).
TestCase {
    id: tc

    name: "SablePower"
    when: windowShown

    // A folder for pictures; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        PowerMenu {
            id: menu
        }
    }
    SignalSpy {
        id: locked
        target: menu
        signalName: "lockRequested"
    }
    SignalSpy {
        id: restarted
        target: menu
        signalName: "rebootRequested"
    }

    function part(name) {
        return findChild(menu, name);
    }

    function initTestCase() {
        win.requestActivate();
        tryCompare(win, "active", true);
    }

    function init() {
        locked.clear();
        restarted.clear();
        menu.show();
        wait(250);
    }

    function cleanup() {
        menu.hide();
        tryVerify(() => !menu.visible);
    }

    function test_fourChoices() {
        for (const id of ["lock", "reboot", "shutdown", "emergency"])
            verify(part("power-" + id));
        if (shots)
            grabImage(win.contentItem).save(shots + "/power.png");
        mouseClick(part("power-lock"));
        compare(locked.count, 1);
    }

    function test_restartIsAskedAgain() {
        mouseClick(part("power-reboot"));
        compare(restarted.count, 0);
        verify(part("powerQuestion").visible);
        wait(50);
        mouseClick(part("power-confirm"));
        compare(restarted.count, 1);
    }

    function test_enterNeedsAnAim() {
        keyClick(Qt.Key_Return);
        compare(locked.count, 0);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Left);
        keyClick(Qt.Key_Return);
        compare(locked.count, 1);
    }
}
