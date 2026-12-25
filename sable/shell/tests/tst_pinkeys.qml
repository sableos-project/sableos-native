import QtTest
import "../../../shell/qml/core/PinKeys.js" as PinKeys

// The letters that type a PIN: the Q25's unless the phone's profile has its own.
TestCase {
    name: "PinKeys"

    function test_theQ25sLetters() {
        compare(PinKeys.digit(Qt.Key_W), "1");
        compare(PinKeys.digit(Qt.Key_C), "9");
        compare(PinKeys.digit(Qt.Key_Q), "");
        compare(PinKeys.digit(Qt.Key_0), "0");
        compare(PinKeys.letter("0"), "");
    }

    // The Titan 2's, whose Q is 0 and whose bottom row starts a key later.
    function test_aPhoneCanHaveItsOwn() {
        const letters = PinKeys.lettersOf("QWERSDFXCV");
        compare(letters[0], "Q");
        compare(letters[1], "W");
        compare(letters[7], "X");
        compare(letters[9], "V");
    }
}
