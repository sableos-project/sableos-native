import QtQuick
import QtQuick.Window
import QtTest
import KeyboardTest
import "../../../shell/qml/keyboard/Core"

// The shell's keyboard typing into a real text field: everything it does has
// to arrive as input-method events and keys the field applies.
TestCase {
    id: root

    function init() {
        field.text = "";
        field.inputMethodHints = Qt.ImhNone;
        window.requestActivate();
        field.forceActiveFocus();
        tryVerify(() => field.activeFocus);
        keyboard.active = false;
        keyboard.active = true;
        keyboard.fieldHints = Qt.ImhNone;
        acceptedSpy.clear();
    }

    function type(text) {
        for (const ch of text) {
            if (ch === " ")
                keyboard.handleSpace();
            else
                keyboard.handleKeyPress(ch);
        }
    }

    // Keys as the layout sends them: shifted letters come capitalised.
    function tap(text) {
        for (const ch of text) {
            if (ch === " ")
                keyboard.handleSpace();
            else
                keyboard.handleKeyPress(keyboard.shifted || keyboard.capsLock ? ch.toUpperCase() : ch);
        }
    }

    // Spaces typed now count as separate taps, not a double tap.
    function pauseSpace() {
        keyboard.lastSpaceTime = 0;
    }

    function findKey(item, label) {
        const children = item.children || [];
        for (let i = 0; i < children.length; ++i) {
            const child = children[i];
            if (child.visible && child.displayText === label && child.clicked !== undefined)
                return child;
            const found = findKey(child, label);
            if (found)
                return found;
        }
        return null;
    }

    function test_typesIntoField() {
        type("hi");
        compare(field.text, "hi");
    }

    function test_backspaceDeletesLastCharacter() {
        type("hit");
        keyboard.handleBackspace();
        compare(field.text, "hi");
        compare(keyboard.currentWord, "hi");
    }

    function test_enterActivatesField() {
        type("hi");
        keyboard.handleEnter();
        compare(acceptedSpy.count, 1);
        compare(field.text, "hi");
    }

    function test_cursorKeysMoveTheCursor() {
        type("abc");
        keyboard.inputContext.sendCursorKey(Qt.Key_Left);
        keyboard.inputContext.sendCursorKey(Qt.Key_Left);
        compare(field.cursorPosition, 1);
        keyboard.inputContext.sendCursorKey(Qt.Key_Right);
        compare(field.cursorPosition, 2);
    }

    function test_tappedKeyTypes() {
        keyboard.currentLayout = "qwerty";
        keyboard.shifted = false;
        const key = findKey(keyboard, "a");
        verify(key, "a key");
        mouseClick(key);
        compare(field.text, "a");
    }

    function test_touchSymbolSecondPage() {
        keyboard.currentLayout = "symbols";
        tryVerify(() => findKey(keyboard, "1") !== null);
        const firstDigit = findKey(keyboard, "1");
        const firstRow2 = findKey(keyboard, "@");
        const firstRow3 = findKey(keyboard, "*");
        verify(firstDigit && firstRow2 && firstRow3);
        let key = findKey(keyboard, "=\\<");
        verify(key, "second symbol page key");
        mouseClick(key);
        // A page switch keeps the existing key objects, including their
        // hit areas. Replacing a Repeater model would recreate them.
        compare(findKey(keyboard, "`"), firstDigit);
        compare(findKey(keyboard, "\\"), firstRow2);
        compare(findKey(keyboard, "<"), firstRow3);
        verify(!findKey(keyboard, "1"));
        let expected = "";
        for (const symbol of ["[", "]", "{", "}", "<", ">", "\\", "|", "%", "^", "="]) {
            key = findKey(keyboard, symbol);
            verify(key, "symbol " + symbol);
            mouseClick(key);
            expected += symbol;
            compare(field.text, expected, "tap " + symbol);
            compare(keyboard.currentLayout, "symbols");
            verify(findKey(keyboard, "123"), "second page must stay selected");
        }
        compare(field.text, "[]{}<>\\|%^=");
        key = findKey(keyboard, "123");
        verify(key);
        mouseClick(key);
        compare(findKey(keyboard, "1"), firstDigit);
        compare(findKey(keyboard, "@"), firstRow2);
        compare(findKey(keyboard, "*"), firstRow3);
        verify(!findKey(keyboard, "}"));
        mouseClick(firstDigit);
        compare(field.text, expected + "1");

        // Exiting the symbol layout resets it to the first page.
        key = findKey(keyboard, "=\\<");
        verify(key);
        mouseClick(key);
        key = findKey(keyboard, "ABC");
        verify(key);
        mouseClick(key);
        compare(keyboard.currentLayout, "qwerty");
        keyboard.currentLayout = "symbols";
        compare(findKey(keyboard, "1"), firstDigit);
        verify(!findKey(keyboard, "}"));
    }

    function test_tenSevenVerbatimFields() {
        for (const hints of [Qt.ImhEmailCharactersOnly, Qt.ImhUrlCharactersOnly, Qt.ImhHiddenText | Qt.ImhSensitiveData, Qt.ImhNoPredictiveText]) {
            keyboard.fieldHints = hints;
            field.text = "";
            type("test.name+123@example.org  omw  ");
            compare(field.text, "test.name+123@example.org  omw  ");
            compare(keyboard.currentPredictions, []);
        }
    }

    function test_tenSevenProseShortcut() {
        type("omw ");
        compare(field.text, "On my way! ");
    }

    function test_plainFieldDoesNotKeepPredictionState() {
        type("teh");
        keyboard.fieldHints = Qt.ImhSensitiveData | Qt.ImhHiddenText;
        field.text = "";
        type("abc  ");
        keyboard.acceptPrediction("unexpected");
        compare(field.text, "abc  ");
        compare(keyboard.currentWord, "");
        compare(keyboard.currentPredictions, []);
        compare(keyboard.recentContext, "");
        verify(!keyboard.canUndoAutoCorrect);
    }

    function test_shiftTogglesAndDoubleTapLocks() {
        keyboard.shifted = false;
        keyboard.handleShift();
        verify(keyboard.shifted);
        keyboard.handleShift();
        verify(keyboard.capsLock);
        type("ab");
        verify(keyboard.shifted);
        keyboard.handleShift();
        verify(!keyboard.capsLock && !keyboard.shifted);
    }

    // A search field asks for lowercase, so nothing shifts it on its own:
    // a tapped shift is still for one letter, not a caps lock.
    function test_shiftLastsOneLetterInALowercaseField() {
        field.inputMethodHints = Qt.ImhPreferLowercase;
        keyboard.inputContext.detectInputMode();
        verify(!keyboard.inputContext.shouldAutoCapitalize);
        keyboard.shifted = false;
        keyboard.handleShift();
        tap("car");
        compare(field.text, "Car");
        verify(!keyboard.shifted);
    }

    function test_sentencePunctuationShifts() {
        type("hi");
        verify(!keyboard.shifted);
        type("?");
        verify(keyboard.shifted);
        compare(keyboard.currentWord, "");
    }

    function test_spaceShiftsOnlyAtSentenceStart() {
        type("hello ");
        verify(!keyboard.shifted);
        type("there. ");
        verify(keyboard.shifted);
    }

    // Qt's text-input v2 reports the field's hints on every commit.
    function test_unchangedHintsLeaveShiftAlone() {
        type("hello ");
        keyboard.refreshFieldHints();
        verify(!keyboard.shifted);
    }

    // The app answers three edits late: "Friday. " when it has "Friday. So ".
    function test_laggingFieldDoesNotCapitaliseAfterAWord() {
        lagging.reset("Friday.");
        lagging.forceActiveFocus();
        tryVerify(() => lagging.activeFocus);
        keyboard.active = false;
        keyboard.active = true;
        lagging.lag = 3;
        tap(" so ");
        compare(lagging.text, "Friday. So ");
        verify(!keyboard.shifted);
        tap("ok. ");
        verify(keyboard.shifted);
    }

    function test_predictionMidSentenceDoesNotShift() {
        type("say hel");
        keyboard.acceptPrediction("hello");
        verify(!keyboard.shifted);
    }

    function test_fieldHintsPickTheMode() {
        field.inputMethodHints = Qt.ImhEmailCharactersOnly;
        keyboard.inputContext.detectInputMode();
        compare(keyboard.inputContext.inputMode, "email");
        compare(keyboard.inputContext.recommendedLayout, "email");
        verify(!keyboard.inputContext.shouldAutoCapitalize);
        verify(!keyboard.inputContext.shouldAutoCorrect);
        field.inputMethodHints = Qt.ImhDialableCharactersOnly;
        keyboard.inputContext.detectInputMode();
        compare(keyboard.inputContext.inputMode, "phone");
        verify(!keyboard.inputContext.shouldShowPredictions);
        field.inputMethodHints = Qt.ImhNone;
        keyboard.inputContext.detectInputMode();
        compare(keyboard.inputContext.inputMode, "text");
    }

    function test_autocorrectReplacesWord() {
        type("teh ");
        compare(field.text, "the ");
    }

    function test_punctuationStartsANewWord() {
        type("(teh ");
        compare(field.text, "(the ");
        type("dont-teh:teh ");
        compare(field.text, "(the dont-teh:the ");
    }

    function test_autocorrectKeepsCapitals() {
        field.text = "Friday.";
        field.cursorPosition = field.text.length;
        tap(" teh ");
        compare(field.text, "Friday. The ");
        keyboard.handleShift();
        keyboard.handleShift();
        verify(keyboard.capsLock);
        tap("teh ");
        compare(field.text, "Friday. The THE ");
    }

    function test_autocorrectKeepsEarlierText() {
        field.text = "I said";
        field.cursorPosition = field.text.length;
        type(" teh ");
        compare(field.text, "I said the ");
    }

    function test_autocorrectSkipsWordTheFieldDoesNotHave() {
        type("teh");
        field.insert(field.cursorPosition, "s");
        type(" ");
        compare(field.text, "tehs ");
    }

    function test_autocorrectSkipsWordJoinedToEarlierText() {
        field.text = "x";
        field.cursorPosition = 1;
        type("teh ");
        compare(field.text, "xteh ");
    }

    function test_autocorrectSkipsAfterCursorMoved() {
        type("teh");
        field.cursorPosition = 0;
        type(" ");
        compare(field.text, " teh");
    }

    function test_autocorrectSkipsSelection() {
        type("teh");
        field.select(0, 3);
        type(" ");
        compare(field.text, " ");
    }

    function test_plainFieldIsNotCorrected() {
        keyboard.fieldHints = Qt.ImhNoPredictiveText;
        type("teh ");
        compare(field.text, "teh ");
    }

    function test_backspaceUndoesAutocorrect() {
        type("teh ");
        keyboard.handleBackspace();
        compare(field.text, "teh ");
        keyboard.handleBackspace();
        compare(field.text, "teh");
    }

    function test_undoLeavesChangedTextAlone() {
        type("teh ");
        field.insert(field.cursorPosition, "x");
        keyboard.handleBackspace();
        compare(field.text, "the ");
    }

    function test_doubleSpaceEndsSentence() {
        type("hello  ");
        compare(field.text, "hello. ");
        verify(keyboard.shifted);
    }

    function test_doubleSpaceAfterCorrection() {
        type("teh  ");
        compare(field.text, "the. ");
    }

    function test_doubleSpaceAfterPunctuationStaysSpaces() {
        type("hi.  ");
        compare(field.text, "hi.  ");
    }

    function test_slowSpacesStaySpaces() {
        type("hello ");
        pauseSpace();
        type(" ");
        compare(field.text, "hello  ");
        verify(!keyboard.shifted);
    }

    function test_doubleSpaceOffWithoutAutoCapitals() {
        keyboard.fieldHints = Qt.ImhNoAutoUppercase;
        type("hello  ");
        compare(field.text, "hello  ");
    }

    function test_predictionReplacesWordAndAddsSpace() {
        field.text = "say";
        field.cursorPosition = 3;
        type(" hel");
        keyboard.acceptPrediction("hello");
        compare(field.text, "say hello ");
        compare(keyboard.currentWord, "");
    }

    function test_punctuationTakesThePredictionsSpace() {
        type("hel");
        keyboard.acceptPrediction("hello");
        type(",");
        compare(field.text, "hello, ");
        type("wor");
        keyboard.acceptPrediction("world");
        type(".");
        compare(field.text, "hello, world. ");
    }

    function test_letterKeepsThePredictionsSpace() {
        type("hel");
        keyboard.acceptPrediction("hello");
        type("w,");
        compare(field.text, "hello w,");
    }

    function test_predictionAfterSpaceIsInserted() {
        type("hi ");
        keyboard.acceptPrediction("there");
        compare(field.text, "hi there ");
    }

    function test_predictionOnlyCompletesWordTheFieldDoesNotHave() {
        field.text = "x";
        field.cursorPosition = 1;
        type("hel");
        keyboard.acceptPrediction("hello");
        compare(field.text, "xhello ");
    }

    function test_predictionLeavesWordItCannotReplace() {
        field.text = "x";
        field.cursorPosition = 1;
        type("teh");
        keyboard.acceptPrediction("the");
        compare(field.text, "xteh");
    }

    name: "MarathonKeyboard"
    when: windowShown

    Window {
        id: window

        width: 400
        height: 700
        visible: true

        TextInput {
            id: field

            width: parent.width
            height: 40
        }

        LaggingField {
            id: lagging

            y: 40
            width: parent.width
            height: 20
        }

        SableKeyboard {
            id: keyboard

            y: 60
            width: parent.width
        }
    }

    SignalSpy {
        id: acceptedSpy

        target: field
        signalName: "accepted"
    }
}
