import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell

TestCase {
    id: tc

    name: "SableWordBar"
    when: windowShown

    // A folder for a picture; none unless asked for.
    property string shots

    Window {
        id: win

        width: Constants.screenWidth
        height: Constants.screenHeight
        visible: true
        color: "black"

        SableWordBar {
            id: bar

            anchors.bottom: parent.bottom
            width: parent.width
        }
    }

    // The field gets `text`, the bar the key, and the words come.
    function type(text, words) {
        bar.context.text += text;
        TrackpadInput.keyTyped();
        wait(100);
        if (words) {
            Dictionary.suggestions = words;
            tryCompare(bar, "words", words);
        }
    }

    function init() {
        bar.blocked = false;
        bar.context.text = "";
        TrackpadInput.inField = true;
        InputMethodEngine.hints = 0;
        SettingsManagerCpp.keyboardPredictiveText = true;
        Dictionary.suggestions = [];
        bar.close();
    }

    function test_theBarComesWithTheFirstLetter() {
        verify(!bar.open);
        compare(bar.reservedHeight, 0);
        type("th", ["the", "that", "this"]);
        verify(bar.open);
        compare(bar.reservedHeight, bar.height);
        compare(bar.context.keyboardRectangle.height, bar.height);
        if (tc.shots !== "")
            grabImage(win.contentItem).save(tc.shots + "/wordbar.png");
        TrackpadInput.inField = false;
        bar.recheck();
        tryCompare(bar, "open", false);
    }

    function test_aSwipeUpTakesTheWordAboveTheFinger() {
        type("see you Tom", ["Tomorrow", "Tomato", "Tom"]);
        TrackpadInput.suggestionSwiped(0);
        compare(bar.context.text, "see you Tomorrow ");
        type("th", ["the", "that", "this"]);
        TrackpadInput.suggestionSwiped(2);
        compare(bar.context.text, "see you Tomorrow this ");
    }

    function test_aTapTakesAWordToo() {
        type("he", ["the", "her", "hello"]);
        const cell = findChild(bar, "word1");
        mouseClick(cell);
        compare(bar.context.text, "her ");
    }

    function test_nothingAboveTheFingerIsNothing() {
        type("zq", ["zquare"]);
        TrackpadInput.suggestionSwiped(1);
        compare(bar.context.text, "zq");
    }

    function test_wordsKeepTheCaseTyped() {
        bar.context.text = "TH";
        TrackpadInput.keyTyped();
        tryCompare(bar, "word", "TH");
        Dictionary.suggestions = ["the"];
        tryCompare(bar, "words", ["THE"]);
        bar.close();
        bar.context.text = "Th";
        TrackpadInput.keyTyped();
        tryCompare(bar, "word", "Th");
        tryCompare(bar, "words", ["The"]);
    }

    function test_aSwipeLeftDeletesTheWordBefore() {
        bar.context.text = "see you soon ";
        TrackpadInput.wordSwiped();
        compare(bar.context.text, "see you ");
        TrackpadInput.wordSwiped();
        compare(bar.context.text, "see ");
        bar.blocked = true;
        TrackpadInput.wordSwiped();
        compare(bar.context.text, "see ");
    }

    function test_passwordsAndNumbersHaveNoWords() {
        InputMethodEngine.hints = Qt.ImhSensitiveData;
        type("th");
        verify(!bar.open);
        InputMethodEngine.hints = 0;
        SettingsManagerCpp.keyboardPredictiveText = false;
        type("e");
        verify(!bar.open);
    }

    function test_noWordsWhileLocked() {
        type("th", ["the", "that", "this"]);
        bar.blocked = true;
        verify(!bar.open);
        TrackpadInput.suggestionSwiped(0);
        compare(bar.context.text, "th");
    }
}
