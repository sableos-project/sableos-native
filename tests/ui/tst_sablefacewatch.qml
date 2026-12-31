import MarathonOS.Shell
import QtQuick
import QtTest

// When the camera looks for the owner's face.
TestCase {
    id: testCase

    name: "SableFaceWatch"

    Component {
        id: watchComponent

        SableFaceWatch {
            property int looks: 0

            screenOn: false
            ready: true
            onLook: looks++
        }
    }

    function asleep() {
        const watch = createTemporaryObject(watchComponent, testCase);
        watch.locked = true;
        wait(0);
        return watch;
    }

    function test_looksOnceAtEachWake() {
        const watch = asleep();
        compare(watch.looks, 0);
        watch.screenOn = true;
        tryCompare(watch, "looks", 1);
        watch.screenOn = false;
        wait(0);
        watch.screenOn = true;
        tryCompare(watch, "looks", 2);
    }

    function test_aMessageOnTheScreenIsNoLook() {
        const watch = asleep();
        watch.wokenByNote = true;
        watch.screenOn = true;
        wait(0);
        compare(watch.looks, 0);
        // Until the owner touches it.
        watch.wokenByNote = false;
        tryCompare(watch, "looks", 1);
    }

    // Locked from the power menu: it doesn't open again at once.
    function test_aLockWithTheScreenOnStays() {
        const watch = createTemporaryObject(watchComponent, testCase);
        watch.screenOn = true;
        watch.wokeAt = Date.now() - 5000;
        watch.locked = true;
        wait(0);
        compare(watch.looks, 0);
        watch.padUp = true;
        compare(watch.looks, 1);
    }

    // The delayed lock falls as the phone wakes.
    function test_aLockThatFallsAtTheWakeLooks() {
        const watch = createTemporaryObject(watchComponent, testCase);
        watch.screenOn = true;
        watch.locked = true;
        tryCompare(watch, "looks", 1);
    }

    function test_notDuringACallNorOnceUnlocked_data() {
        return [
            {
                tag: "call",
                name: "busy"
            },
            {
                tag: "unlocked",
                name: "unlocking"
            }
        ];
    }
    function test_notDuringACallNorOnceUnlocked(data) {
        const watch = asleep();
        watch[data.name] = true;
        watch.screenOn = true;
        wait(0);
        compare(watch.looks, 0);
    }
}
