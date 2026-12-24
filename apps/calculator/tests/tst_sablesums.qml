import QtQuick
import QtTest
import Sailfish.Silica 1.0
import "../sable/Sums.js" as Sums
import "../sable/Units.js" as Units
import ".."

// SableOS's calculator on the Q25's screen.
TestCase {
    id: testCase

    name: "SableSums"
    when: windowShown
    visible: true
    width: 720
    height: 650

    property var app
    property var page
    // A folder for pictures; none unless asked for.
    property string shots

    Component {
        id: value
        QtObject {
            property var value
        }
    }
    Component {
        id: appComponent
        CalculatorApp {
            width: 720
            height: 650
        }
    }

    function open(view) {
        app = createTemporaryObject(appComponent, testCase, {
            historyStore: value.createObject(testCase, {
                value: "[]"
            }),
            viewStore: value.createObject(testCase, {
                value: view
            }),
            unitStore: value.createObject(testCase, {
                value: "length/m"
            })
        });
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        page = app.pageStack.currentPage;
        page.forceActiveFocus();
        tryVerify(() => page.activeFocus);
        waitForRendering(page);
    }

    function shot(name) {
        if (shots === "")
            return;
        wait(150);
        grabImage(app).save(shots + "/calculator-" + name + ".png");
    }

    function type(text) {
        for (const c of text)
            keyClick(c);
    }

    function result() {
        return findChild(page, "result").text;
    }

    function test_work_data() {
        return [["1+2×3", 7], ["(1+2)×3", 9], ["2^3^2", 512], ["−2²", -4], ["50+10%", 55], ["200−25%", 150], ["200×10%", 20], ["√(16)", 4], ["√16+9", 13], ["2π", 2 * Math.PI], ["3(4+1)", 15], ["sin(30)", 0.5], ["sin(180)", 0], ["cos(60)", 0.5], ["atan(1)", 45], ["5!", 120], ["7 mod 4", 3], ["2×−3", -6], ["1.5e3+1", 1501], ["log(1000)", 3], ["ln(e)", 1], ["ans+1", 43], ["(2+3", 5], ["0.1+0.2", 0.3]].map(r => ({
                    tag: r[0],
                    value: r[1]
                }));
    }

    function test_work(data) {
        fuzzyCompare(Sums.work(data.tag, 42, false).value, data.value, 1e-9);
    }

    function test_wrong() {
        compare(Sums.work("5÷0", 0, false).error, "zero");
        compare(Sums.work("5+", 0, false).error, "unfinished");
        compare(Sums.work("5)", 0, false).error, "wrong");
        compare(Sums.work("√(−1)", 0, false).error, "wrong");
        compare(Sums.work("tan(90)", 0, false).error, "wrong");
        compare(Sums.work("5x", 0, false).error, "wrong");
        fuzzyCompare(Sums.work("sin(π÷2)", 0, true).value, 1, 1e-12);
    }

    function test_typing() {
        compare(Sums.typed("2", 1, "+").text, "2 + ");
        compare(Sums.typed("2 + ", 4, "*").text, "2 × ");
        compare(Sums.typed("2 × ", 4, "-").text, "2 × −");
        compare(Sums.typed("", 0, "+").text, "");
        compare(Sums.typed("1.5", 3, ".").text, "1.5");
        compare(Sums.erased("2 + ", 4).text, "2");
        compare(Sums.erased("sin(", 4).text, "");
        compare(Sums.negated("5 − 3", 5).text, "5 − −3");
        compare(Sums.negated("5 − −3", 6).text, "5 − 3");
        compare(Sums.negated("5−3", 3).text, "5−−3");
    }

    function test_sum() {
        open("scientific");
        // On the Q25's keys: W X F M D E, A, W M W D.
        type("wxfmde");
        compare(result(), "186.52");
        type("a");
        type("wmwd");
        compare(page.text, "186.52 × 1.15");
        compare(result(), "214.498");
        shot("scientific");
        keyClick(Qt.Key_Return);
        compare(app.calc.lastAnswer, 214.498);
        compare(app.calc.history.length, 1);
        compare(app.calc.history[0].expression, "186.52 × 1.15");
        // On from the result.
        type("+1");
        compare(page.text, "214.498 + 1");
        keyClick(Qt.Key_Return);
        type("7");
        compare(page.text, "7");
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Up);
        shot("earlier");
        keyClick(Qt.Key_Backspace);
        keyClick(Qt.Key_Return);
        compare(page.text, "214.498");
        keyClick(Qt.Key_Delete);
        compare(page.text, "");
    }

    function test_cursorAndFunctions() {
        open("scientific");
        type("12");
        keyClick(Qt.Key_Left);
        type("5");
        compare(page.text, "152");
        keyClick(Qt.Key_Delete);
        type("j30y");
        compare(page.text, "sin(30)");
        compare(result(), "0.5");
        mouseClick(findChild(page, "key-×"));
        mouseClick(findChild(page, "key-²"));
        mouseClick(findChild(page, "key-back"));
        mouseClick(findChild(page, "key-C"));
        compare(page.text, "");
        type("5/0");
        keyClick(Qt.Key_Return);
        compare(result(), "Can't divide by 0");
        type("2");
        compare(page.problem, "");
        keyClick(Qt.Key_Menu);
        verify(page.menu.open);
        shot("menu");
        page.menu.close();
    }

    function test_basic() {
        open("basic");
        type("8");
        mouseClick(findChild(page, "key-−"));
        type("3");
        shot("basic");
        keyClick(Qt.Key_Return);
        compare(result(), "5");
        mouseClick(findChild(page, "key-±"));
        compare(page.text, "−5");
        keyClick(Qt.Key_Space);
        compare(page.view, "scientific");
        compare(app.viewStore.value, "scientific");
    }

    function test_units() {
        for (const k of Units.KINDS)
            for (const from of k.units)
                for (const to of k.units)
                    fuzzyCompare(Units.convert(Units.convert(3.7, from, to), to, from), 3.7, 1e-9, k.id + " " + from[0] + " " + to[0]);
        const t = Units.kind("temperature").units;
        fuzzyCompare(Units.convert(212, t[1], t[0]), 100, 1e-9);
        fuzzyCompare(Units.convert(0, t[0], t[2]), 273.15, 1e-9);
        const f = Units.kind("fuel").units;
        fuzzyCompare(Units.convert(30, f[1], f[0]), 7.8405, 1e-3);
        const l = Units.kind("length").units;
        fuzzyCompare(Units.convert(1, l[4], l[1]), 1.609344, 1e-9);
    }

    function test_convert() {
        open("convert");
        const view = findChild(page, "converter").item;
        compare(findChild(page, "kind").text, "Length");
        type("w0");
        compare(view.typed, "10");
        const list = findChild(page, "units");
        compare(findChild(list.itemAtIndex(0), "value").text, "0.01 km");
        shot("convert");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(findChild(page, "unit").text, "centimeters");
        compare(view.typed, "1000");
        type("5");
        compare(view.typed, "5");
        compare(app.unitStore.value, "length/cm");
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Right);
        compare(view.kind.id, "temperature");
        type("d");
        type("i");
        compare(view.typed, "-5");
        compare(findChild(findChild(page, "units").itemAtIndex(0), "value").text, "23 °F");
        shot("temperature");
        keyClick(Qt.Key_K);
        verify(page.menu.open);
        page.menu.close();
        keyClick(Qt.Key_Space);
        compare(page.view, "basic");
    }
}
