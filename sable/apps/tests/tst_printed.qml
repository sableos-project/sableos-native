import QtQuick
import QtTest
import "../ui"
import "../ui/Printed.js" as Printed

// What is printed on the letters, as each phone's keyboard has it.
TestCase {
    name: "Printed"

    readonly property string titan2: "@.8526*#_+\"'?,/:034(-917)!"

    function test_theBlackBerryKeyboardWithoutAProfile() {
        compare("wersdfzxc".split("").map(Printed.digit).join(""), "123456789");
        compare(Printed.sign("O"), "+");
        compare(Printed.sign("5"), "5");
        compare(Printed.digit("q"), "");
    }

    function test_theProfilesSigns() {
        const signs = Printed.signsOf(titan2);
        compare("qwersdfxcv".split("").map(l => signs[l]).join(""), "0123456789");
        compare(signs.z, "!");
    }
}
