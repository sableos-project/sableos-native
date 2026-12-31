import MarathonOS.Shell
import QtQuick
import QtTest

// An app that asks for the phone's PIN before it shows anything.
TestCase {
    id: testCase

    name: "SableAppLock"
    when: windowShown
    visible: true
    width: 720
    height: 640

    property string shots

    Component {
        id: lockComponent

        SableAppLock {
            property int opens: 0

            width: testCase.width
            height: testCase.height
            onOpened: opens++
        }
    }

    function init() {
        Tasks.shutApps = ["photos"];
        Security.hasQuickPIN = true;
        Security.isLockedOut = false;
        Security.fingerprintAvailable = false;
        Security.fingerWaits = 0;
        Security.attempts = [];
        SessionStore.isLocked = false;
    }

    function inFront(app) {
        const lock = createTemporaryObject(lockComponent, testCase);
        lock.appId = app;
        return lock;
    }

    function test_onlyOverItsOwnApps() {
        const lock = inFront("notes");
        verify(!lock.shut && !lock.visible);
        lock.appId = "photos";
        verify(lock.shut && lock.visible && lock.activeFocus);
        lock.appId = "";
        verify(!lock.visible);
        compare(lock.opens, 0);
    }

    function test_thePinOpensIt() {
        const lock = inFront("photos");
        tryCompare(lock, "settled", true);
        for (const key of ["1", "2", "3"])
            keyClick(key);
        keyClick(Qt.Key_Return);
        compare(Security.attempts, []); // Too short.
        keyClick("4");
        keyClick("5");
        keyClick(Qt.Key_Backspace);
        if (shots !== "") {
            wait(300);
            grabImage(lock).save(shots + "/app-lock.png");
        }
        keyClick(Qt.Key_Return);
        compare(Security.attempts, ["1234"]);
        Security.authenticationFailed("Incorrect PIN");
        compare(findChild(lock, "appLockText").text, "Incorrect PIN");
        compare(lock.typed, "");
        verify(lock.shut);
        mouseClick(findChild(lock, "appLock7"));
        compare(lock.typed, "7");
        for (const key of ["1", "2", "3", "4", "5"])
            keyClick(key);
        compare(Security.attempts, ["1234", "712345"]); // The sixth gives it.
        Security.authenticationSuccess();
        verify(!lock.shut);
        compare(lock.opens, 1);
    }

    function test_theFingerOpensIt() {
        Security.fingerprintAvailable = true;
        const lock = inFront("photos");
        // The finger that unlocked the phone opens no app.
        Security.authenticationSuccess();
        verify(lock.shut);
        tryCompare(Security, "fingerWaits", 1);
        lock.awake = false;
        compare(Security.fingerWaits, 0);
        lock.awake = true;
        compare(Security.fingerWaits, 1);
        Security.authenticationSuccess();
        verify(!lock.shut);
        compare(Security.fingerWaits, 0);
    }

    function test_withoutAPinThePasswordOpensIt() {
        Security.hasQuickPIN = false;
        const lock = inFront("photos");
        verify(findChild(lock, "appLockLine").activeFocus);
        for (const key of ["a", "b", "1"])
            keyClick(key);
        keyClick(Qt.Key_Return);
        compare(Security.attempts, ["ab1"]);
    }
}
