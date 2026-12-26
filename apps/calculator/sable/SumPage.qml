pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Sums.js" as Sums
import "ui"
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed

// The calculator. A whole sum is typed, with its result shown as it grows;
// letters type the digits and signs printed on them, without Alt, and the
// others the functions beside them. Enter works it out, Up goes into the
// earlier ones. Space goes on to the next tab.
SablePage {
    id: page

    property var app
    readonly property var calc: app.calc
    property string view: "scientific"
    property string text: ""
    property int at: 0
    // The sum just worked out, its result large; the next sign goes on from it.
    property string done: ""
    property string problem: ""
    property bool radians: false
    readonly property var now: Sums.work(text, calc.lastAnswer, radians)
    readonly property var history: calc.history
    readonly property string large: problem !== "" ? problem : done !== "" ? calc.fmt(calc.lastAnswer) : text === "" ? "0" : Sums.plain(text) ? numbers(text) : now.value !== undefined ? calc.fmt(now.value) : numbers(text)

    objectName: "sumPage"
    steps: true

    // The function letters: what is left of the keyboard.
    readonly property var letters: ({
            "u": "²",
            "q": "√",
            "p": "π",
            "j": "sin",
            "k": "cos",
            "l": "tan",
            "v": "^",
            "h": "%",
            "#": "√"
        })

    function show(name) {
        view = name;
        page.forceActiveFocus();
        if (name === "convert" && (done !== "" || now.value !== undefined) && text !== "")
            converter.item.take(done !== "" ? calc.lastAnswer : now.value);
    }

    // Numbers in the text with the user's own marks.
    function numbers(s) {
        return s.replace(/\d[\d.]*/g, n => calc.fmtEntry(n));
    }

    function set(next) {
        text = next.text;
        at = next.at;
    }

    function type(sign) {
        problem = "";
        if (done !== "") {
            // An operator goes on from the result, anything else starts anew.
            const goesOn = /^[-+−×÷*\/^²³!%]$/.test(sign) || sign === "mod";
            const result = calc.lastAnswer < 0 || /e/.test(String(calc.lastAnswer)) ? "ans" : String(calc.lastAnswer);
            done = "";
            set({
                text: goesOn ? result : "",
                at: goesOn ? result.length : 0
            });
        }
        set(Sums.typed(text, at, sign));
    }

    function erase() {
        problem = "";
        if (done !== "") {
            text = done;
            at = text.length;
            done = "";
            return;
        }
        set(Sums.erased(text, at));
    }

    function clear() {
        problem = "";
        done = "";
        set({
            text: "",
            at: 0
        });
    }

    function work() {
        if (text === "" || done !== "")
            return;
        const r = now;
        if (r.value === undefined) {
            problem = r.error === "zero" ? qsTr("Can't divide by 0") : r.error === "unfinished" ? "" : qsTr("That can't be worked out");
            return;
        }
        if (!Sums.plain(text))
            app.keep(numbers(text), r.value);
        else
            calc.lastAnswer = r.value;
        done = text;
        at = text.length;
    }

    function press(sign) {
        switch (sign) {
        case "C":
            return clear();
        case "back":
            return erase();
        case "=":
            return work();
        case "±":
            if (done !== "") {
                const value = -calc.lastAnswer;
                done = "";
                return set({
                    text: String(value).replace("-", "−"),
                    at: String(value).length
                });
            }
            return set(Sums.negated(text, at));
        }
        type(sign);
    }

    function copy() {
        Clipboard.text = String(done !== "" ? calc.lastAnswer : now.value !== undefined ? now.value : text);
        Notices.show(qsTr("Copied"));
    }

    function paste() {
        const n = calc.parseNumber(Clipboard.text);
        if (!isFinite(n))
            return Notices.show(qsTr("There is no number to paste"));
        if (done !== "")
            clear();
        const s = String(n).replace("-", "−");
        set({
            text: text.slice(0, at) + s + text.slice(at),
            at: at + s.length
        });
    }

    function use(entry) {
        if (done !== "")
            clear();
        const s = entry.value < 0 ? "(" + String(entry.value).replace("-", "−") + ")" : String(entry.value);
        set({
            text: text.slice(0, at) + s + text.slice(at),
            at: at + s.length
        });
        past.currentIndex = -1;
        page.forceActiveFocus();
    }

    function mainMenu() {
        const put = (sign, name, key) => ({
                    icon: "",
                    name: name,
                    key: key || "",
                    act: () => page.type(sign)
                });
        menu.show("", [
            {
                icon: "copy",
                name: qsTr("Copy the result"),
                key: qsTr("Ctrl C"),
                act: copy
            },
            {
                icon: "paste",
                name: qsTr("Paste"),
                key: qsTr("Ctrl V"),
                act: paste
            }
        ].concat(view === "convert" ? [] : [put("ans", qsTr("Last result")), put("^", qsTr("To the power of"), "V"), put("!", qsTr("Factorial"), "B"), put("mod", qsTr("Remainder (mod)")), put("log", "log"), put("ln", "ln"), put("e", "e"), put("asin", "asin"), put("acos", "acos"), put("atan", "atan"),
            {
                icon: "",
                name: radians ? qsTr("Angles in degrees") : qsTr("Angles in radians"),
                act: () => page.radians = !page.radians
            },
            history.length > 0 ? {
                icon: "delete",
                name: qsTr("Clear earlier sums"),
                act: () => page.calc.history = []
            } : null]));
    }

    keyed: event => {
        if (event.key === Qt.Key_Menu) {
            if (!event.isAutoRepeat)
                mainMenu();
            return true;
        }
        if (event.key === Qt.Key_Space) {
            const views = ["basic", "scientific", "convert"];
            show(views[(views.indexOf(view) + 1) % 3]);
            return true;
        }
        if (event.modifiers & Qt.ControlModifier) {
            if (event.key === Qt.Key_C)
                copy();
            else if (event.key === Qt.Key_V)
                paste();
            else
                return false;
            return true;
        }
        if (view === "convert")
            return converter.item.keyed(event);
        switch (event.key) {
        case Qt.Key_Backspace:
            // Held, it clears.
            if (event.isAutoRepeat)
                clear();
            else
                erase();
            return true;
        case Qt.Key_Delete:
            clear();
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
        case Qt.Key_Equal:
            if (past.currentIndex >= 0)
                use(history[history.length - 1 - past.currentIndex]);
            else
                work();
            return true;
        case Qt.Key_Left:
            if (done === "")
                at = Math.max(0, at - 1);
            return true;
        case Qt.Key_Right:
            if (done === "")
                at = Math.min(text.length, at + 1);
            return true;
        case Qt.Key_Up:
            past.currentIndex = Math.min(past.count - 1, past.currentIndex + 1);
            return true;
        case Qt.Key_Down:
            past.currentIndex = Math.max(-1, past.currentIndex - 1);
            return true;
        }
        const sign = Printed.digit(event.text) || letters[event.text.toLowerCase()] || Printed.sign(event.text);
        if (!/^([0-9.,+\-*\/()!%^²√π−×÷]|sin|cos|tan)$/.test(sign))
            return false;
        past.currentIndex = -1;
        type(sign);
        return true;
    }

    onStatusChanged: if (status === PageStatus.Active)
        page.forceActiveFocus()

    TabRow {
        id: tabs

        width: parent.width
        u: page.u
        current: page.view
        names: [
            {
                id: "basic",
                name: qsTr("Basic")
            },
            {
                id: "scientific",
                name: qsTr("Scientific")
            },
            {
                id: "convert",
                name: qsTr("Convert")
            }
        ]
        onPicked: id => page.show(id)
    }
    Loader {
        id: converter

        objectName: "converter"
        anchors {
            top: tabs.bottom
            bottom: parent.bottom
        }
        width: parent.width
        active: page.view === "convert"
        sourceComponent: ConvertView {
            page: page
        }
    }
    Item {
        anchors {
            top: tabs.bottom
            bottom: grid.top
        }
        width: parent.width
        visible: page.view !== "convert"
        clip: true

        ListView {
            id: past

            objectName: "past"
            anchors {
                top: parent.top
                bottom: sum.top
                bottomMargin: 4 * page.u
            }
            width: parent.width
            clip: true
            verticalLayoutDirection: ListView.BottomToTop
            model: page.history.slice().reverse()
            currentIndex: -1
            highlightMoveDuration: 80

            delegate: Rectangle {
                id: earlier

                required property var modelData
                required property int index
                readonly property bool on: ListView.isCurrentItem

                objectName: "earlier"
                width: past.width
                height: 28 * page.u
                color: on ? Look.raised : Look.black

                Rectangle {
                    width: 3 * page.u
                    height: parent.height
                    color: Look.accent
                    visible: earlier.on
                }
                Text {
                    x: 16 * page.u
                    width: parent.width - 2 * x
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    elide: Text.ElideLeft
                    text: earlier.modelData.expression + " " + earlier.modelData.result
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * page.u
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: page.use(earlier.modelData)
                }
            }
        }
        Text {
            id: sum

            objectName: "sum"
            x: 16 * page.u
            anchors.bottom: result.top
            width: parent.width - 2 * x
            height: 27 * page.u
            horizontalAlignment: Text.AlignRight
            elide: Text.ElideLeft
            textFormat: Text.PlainText
            // A line for the cursor: the sum is not a field to type in.
            text: page.done !== "" ? page.numbers(page.done) + " =" : page.text === "" ? "" : page.at === page.text.length ? page.numbers(page.text) + "|" : page.text.slice(0, page.at) + "|" + page.text.slice(page.at)
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 20 * page.u
            font.weight: Font.Light
        }
        Text {
            id: result

            objectName: "result"
            x: 16 * page.u
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 4 * page.u
            width: parent.width - 2 * x
            height: 62 * page.u
            horizontalAlignment: Text.AlignRight
            verticalAlignment: Text.AlignVCenter
            text: page.large
            fontSizeMode: Text.Fit
            minimumPixelSize: 20 * page.u
            color: page.problem !== "" ? Look.alert : page.done === "" && !Sums.plain(page.text) ? Look.accent : Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: (page.problem !== "" ? 26 : 50) * page.u
            font.weight: Font.Light
        }
    }
    KeyGrid {
        id: grid

        readonly property var topRow: [
            {
                sign: "C",
                name: qsTr("Clear")
            },
            {
                sign: "±",
                name: qsTr("Change sign")
            },
            {
                sign: "%",
                letter: "H"
            },
            {
                sign: "÷",
                letter: "G"
            }
        ]
        readonly property var bottomRow: [
            {
                sign: "(",
                letter: "T"
            },
            {
                sign: ")",
                letter: "Y"
            },
            {
                sign: "back",
                icon: "backspace",
                name: qsTr("Delete")
            },
            {
                sign: "+",
                letter: "O"
            }
        ]

        anchors.bottom: parent.bottom
        width: parent.width
        visible: page.view !== "convert"
        u: page.u
        signs: page.view === "basic" ? topRow.concat([
            {
                sign: "ans",
                text: qsTr("Last"),
                name: qsTr("Last result")
            },
            {
                sign: ".",
                letter: "M"
            },
            {
                sign: "−",
                letter: "I"
            },
            {
                sign: "×",
                letter: "A"
            }
        ], bottomRow) : topRow.concat([
            {
                sign: "√",
                letter: "Q"
            },
            {
                sign: "²",
                text: "x²" // i18n: literal
                ,
                letter: "U"
            },
            {
                sign: "π",
                letter: "P"
            },
            {
                sign: "×",
                letter: "A"
            },
            {
                sign: "sin",
                letter: "J"
            },
            {
                sign: "cos",
                letter: "K"
            },
            {
                sign: "tan",
                letter: "L"
            },
            {
                sign: "−",
                letter: "I"
            }
        ], bottomRow)
        onTyped: sign => page.press(sign)
        onHeld: sign => {
            if (sign === "back")
                page.clear();
        }
    }
}
