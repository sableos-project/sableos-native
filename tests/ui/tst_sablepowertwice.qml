import MarathonOS.Shell
import QtTest

// Two presses of the power key.
TestCase {
    name: "SablePowerTwice"

    SablePowerTwice {
        id: twice
    }

    function init() {
        twice.letGo = 0;
        twice.opened = false;
        twice.busy = false;
        twice.gap = 350;
    }

    function test_theSecondPressOpens() {
        verify(!twice.pressed());
        verify(!twice.released(true));
        verify(twice.pressed());
        verify(twice.released(true));
        // A third is a first again.
        verify(!twice.pressed());
    }

    function test_slowPressesAreTwo() {
        twice.gap = 0;
        twice.pressed();
        twice.released(true);
        verify(!twice.pressed());
    }

    function test_notAfterThePowerMenu() {
        twice.pressed();
        twice.released(false);
        verify(!twice.pressed());
    }

    function test_notInACall() {
        twice.busy = true;
        twice.pressed();
        twice.released(true);
        verify(!twice.pressed());
    }
}
