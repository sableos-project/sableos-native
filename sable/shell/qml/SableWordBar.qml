import MarathonOS.Shell
import QtQuick

// The words over a keyboard whose keys feel touch (Titan 2): as a word is
// typed, three that finish it, each above its third of the keys; after a
// space, what usually comes next. A quick swipe up from the keys takes the one
// above the finger, a tap on it too, and a quick swipe left deletes the word
// before the caret. The bar comes with the first letter, not with the field.
Item {
    id: bar

    // What the words go to.
    readonly property alias context: field
    // The app in front lays itself out above the bar (Silica).
    property bool appMakesRoom: false
    // Something covers what is typed into, or the phone is locked.
    property bool blocked: false
    property bool open: false
    property string word: ""
    property var words: []
    readonly property real reservedHeight: open ? height : 0
    // Search, passwords, addresses and numbers want no words.
    property int fieldHints: 0
    readonly property bool plainField: (fieldHints & (Qt.ImhNoPredictiveText | Qt.ImhSensitiveData | Qt.ImhHiddenText | Qt.ImhUrlCharactersOnly | Qt.ImhEmailCharactersOnly | Qt.ImhDigitsOnly | Qt.ImhFormattedNumbersOnly | Qt.ImhDialableCharactersOnly)) !== 0
    readonly property bool wanted: !blocked && !plainField && SettingsManagerCpp.keyboardPredictiveText

    function close() {
        settle.stop();
        bar.open = false;
        bar.word = "";
        bar.words = [];
    }

    // The word before the caret, "" after a space.
    function wordAtCaret() {
        const text = field.wordsBeforeCursor(1);
        return text !== "" && field.isWordText(text.slice(-1)) ? text : "";
    }

    // The word before that one.
    function wordBefore(word) {
        const text = field.wordsBeforeCursor(word === "" ? 1 : 2);
        const parts = text.slice(0, text.length - word.length).trim().split(/\s+/);
        return parts[parts.length - 1] || "";
    }

    // A suggestion in the case it is typed in.
    function cased(word) {
        const typed = bar.word;
        if (typed.length > 1 && typed === typed.toUpperCase() && typed !== typed.toLowerCase())
            return word.toUpperCase();
        if (typed !== "" && typed.charAt(0) !== typed.charAt(0).toLowerCase())
            return word.charAt(0).toUpperCase() + word.slice(1);
        return word;
    }

    function show(words) {
        bar.words = words.slice(0, 3).map(word => bar.cased(word));
        bar.open = bar.words.length > 0 || bar.word !== "";
    }

    // The field has the key by now: what it says before the caret.
    function read() {
        bar.fieldHints = InputMethodEngine.focusHints();
        if (!bar.wanted || !TrackpadInput.typing()) {
            bar.close();
            return;
        }
        const word = bar.wordAtCaret();
        const before = bar.wordBefore(word);
        // The space after a word: it was meant, and is learnt.
        if (word === "" && bar.word !== "" && before === bar.word)
            Dictionary.learn("", before);
        bar.word = word;
        if (word === "") {
            bar.show(before !== "" && /\s$/.test(field.wordsBeforeCursor(1)) ? Dictionary.nextWords(before) : []);
            return;
        }
        Dictionary.suggest(word, "", before);
        // The words shown stay until the new ones come: the bar never blinks.
        if (Dictionary.suggestedFor === word)
            bar.show(Dictionary.suggestions);
        else
            bar.open = true;
    }

    // The field in front may have changed: the bar never outlives its own.
    function recheck() {
        bar.fieldHints = InputMethodEngine.focusHints();
        if (!bar.wanted || !TrackpadInput.typing()) {
            bar.close();
            return;
        }
        if (bar.open)
            settle.restart();
    }

    function take(index) {
        bar.fieldHints = InputMethodEngine.focusHints();
        const word = bar.words[index];
        if (!bar.open || !word || !bar.wanted || !TrackpadInput.typing() || bar.wordAtCaret() !== bar.word) {
            bar.close();
            return;
        }
        const before = bar.wordBefore(bar.word);
        if (bar.word === "")
            field.insertText(word + " ");
        else if (!field.replaceTextBeforeCursor(bar.word, word + " "))
            return;
        if (SettingsManagerCpp.keyboardHapticStrength !== "off")
            HapticManager.light();
        Dictionary.learn(before, word);
        bar.word = "";
        bar.words = [];
        settle.restart();
    }

    function deleteWord() {
        bar.fieldHints = InputMethodEngine.focusHints();
        if (bar.blocked || bar.plainField || !TrackpadInput.typing()) {
            bar.close();
            return;
        }
        const text = field.wordsBeforeCursor(1);
        if (text === "" || !field.deleteBeforeCursor(text))
            return;
        if (SettingsManagerCpp.keyboardHapticStrength !== "off")
            HapticManager.light();
        bar.word = "";
        settle.restart();
    }

    height: Math.round(46 * Constants.scaleFactor)
    visible: open
    onWantedChanged: {
        if (!wanted)
            close();
    }

    InputContext {
        id: field

        keyboard: bar
        keyboardRectangle: bar.open && bar.parent ? bar.parent.mapToItem(null, bar.x, bar.y, bar.width, bar.height) : Qt.rect(0, 0, 0, 0)
        appsGetKeyboardRectangle: bar.appMakesRoom
    }

    // An app's field says what it holds a moment after the key.
    Timer {
        id: settle

        objectName: "settle"
        interval: 60
        onTriggered: bar.read()
    }

    Connections {
        function onKeyTyped() {
            if (!bar.blocked)
                settle.restart();
        }

        function onSuggestionSwiped(third) {
            bar.take(third);
        }

        function onWordSwiped() {
            bar.deleteWord();
        }

        target: TrackpadInput
    }

    Connections {
        function onSuggestionsChanged() {
            if (bar.open && bar.word !== "" && Dictionary.suggestedFor === bar.word)
                bar.show(Dictionary.suggestions);
        }

        target: Dictionary
    }

    Rectangle {
        anchors.fill: parent
        color: SableLook.raised
    }

    Rectangle {
        width: parent.width
        height: Math.max(1, Math.round(Constants.scaleFactor))
        color: SableLook.line
    }

    Row {
        anchors.fill: parent

        Repeater {
            model: 3

            Item {
                id: cell

                required property int index
                readonly property string word: bar.words[index] ?? ""

                objectName: "word" + index
                width: bar.width / 3
                height: bar.height
                Accessible.name: word
                Accessible.role: Accessible.Button

                Rectangle {
                    anchors.fill: parent
                    visible: press.pressed && cell.word !== ""
                    color: SableLook.accent
                }

                Text {
                    anchors.centerIn: parent
                    width: parent.width - Math.round(12 * Constants.scaleFactor)
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: cell.word
                    color: SableLook.ink
                    font.family: MTypography.fontFamily
                    font.pixelSize: Math.round(17 * Constants.scaleFactor)
                }

                Rectangle {
                    x: parent.width
                    width: Math.max(1, Math.round(Constants.scaleFactor))
                    height: parent.height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    visible: cell.index < 2
                    color: SableLook.line
                }

                MouseArea {
                    id: press

                    anchors.fill: parent
                    onClicked: bar.take(cell.index)
                }
            }
        }
    }
}
