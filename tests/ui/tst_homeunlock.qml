import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../shell/qml/components"

TestCase {
    id: tc

    name: "HomeUnlock"
    when: windowShown

    Window {
        id: win

        width: 720
        height: 720
        visible: true

        MarathonHomeUnlock {
            id: pad

            anchors.fill: parent
            hardwareKeyboard: true
            bootTheme: Qt.resolvedUrl("../../packaging/packages/marathon-plymouth-theme/").toString()
            unlock: HomeUnlockProcess {}
        }
    }

    function init() {
        pad.unlock.submitted = [];
        pad.pin = "";
        pad.error = "";
        win.requestActivate();
        // active is also true while a transient parent has focus.
        tryVerify(() => win.activeFocusItem !== null);
        // compare() is fuzzy, but the pad takes keys only once lift is exactly 1.
        tryVerify(() => pad.lift === 1);
        pad.forceActiveFocus();
    }

    function test_packagedBootArtworkLoads() {
        for (const scale of [1, 2]) {
            pad.deviceScale = scale;
            for (const name of ["bootLogo", "bootWordmark", "bootProgressTrack", "bootProgressFill"]) {
                const image = findChild(pad, name);
                verify(image !== null, name);
                tryCompare(image, "status", Image.Ready);
                verify(image.sourceSize.width > 0 && image.sourceSize.height > 0, name);
                if (name === "bootLogo" || name === "bootWordmark")
                    verify(image.source.toString().endsWith(scale === 2 ? "@2x.png" : name === "bootLogo" ? "marathon-logo.png" : "marathon-wordmark.png"));
            }
        }
        pad.deviceScale = 1;
    }

    // A BlackBerry keyboard's digits sit on letters: the PIN takes them without Alt.
    function test_letterKeysTypeTheirDigits() {
        for (const k of [Qt.Key_W, Qt.Key_E, Qt.Key_R, Qt.Key_Q, Qt.Key_0])
            keyClick(k);
        compare(pad.pin, "1230");
        keyClick(Qt.Key_Backspace);
        compare(pad.pin, "123");
        keyClick(Qt.Key_S);
        keyClick(Qt.Key_Return);
        compare(pad.unlock.submitted, ["1234"]);
    }

    function test_sixDigitsSubmitBySelf() {
        for (const k of [Qt.Key_Z, Qt.Key_X, Qt.Key_C, Qt.Key_D, Qt.Key_F, Qt.Key_1])
            keyClick(k);
        compare(pad.unlock.submitted, ["789561"]);
    }

    function test_aWrongPinClears() {
        for (const k of [Qt.Key_W, Qt.Key_W, Qt.Key_W, Qt.Key_W])
            keyClick(k);
        keyClick(Qt.Key_Enter);
        pad.unlock.rejected();
        compare(pad.pin, "");
        verify(pad.error !== "");
    }

    function test_keysShowTheLetterThatTypesThem() {
        compare(findChild(pad, "key1").subText, "W");
        compare(findChild(pad, "key5").subText, "D");
        compare(findChild(pad, "key0").subText, "");
        keyPress(Qt.Key_E);
        verify(findChild(pad, "key2").down);
        keyRelease(Qt.Key_E);
        verify(!findChild(pad, "key2").down);
        pad.hardwareKeyboard = false;
        compare(findChild(pad, "key1").subText, "");
        pad.hardwareKeyboard = true;
    }
}
