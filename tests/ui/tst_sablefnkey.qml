import QtQuick
import QtTest
import "../../shell/qml/components" as Comp

TestCase {
    id: suite

    name: "SableFnKey"
    when: windowShown

    Comp.SableFnKey {
        id: key

        holdInterval: 40
    }
    SignalSpy {
        id: actions

        target: key
        signalName: "actionRequested"
    }

    function init() {
        key.cancel();
        key.available = true;
        key.pressAction = "home";
        key.holdAction = "none";
        actions.clear();
    }

    function test_standaloneTapWithoutLauncherContext() {
        key.press();
        verify(key.down);
        compare(actions.count, 0);
        key.release();
        compare(actions.count, 1);
        compare(actions.signalArguments[0][0], "home");
        verify(!key.down);
        key.release();
        compare(actions.count, 1);
    }

    function test_chordCancelsTapAndHold() {
        key.holdAction = "switcher";
        key.press();
        key.useChord();
        wait(80);
        key.release();
        compare(actions.count, 0);
    }

    function test_configuredHoldFiresOnlyOnce() {
        key.holdAction = "switcher";
        key.press();
        tryCompare(actions, "count", 1);
        compare(actions.signalArguments[0][0], "switcher");
        key.press();
        key.release();
        compare(actions.count, 1);
    }

    function test_lockOrScreenOffCancelsPendingAction() {
        key.holdAction = "switcher";
        key.press();
        key.available = false;
        key.release();
        wait(80);
        compare(actions.count, 0);
        key.press();
        verify(!key.down);
    }
}
