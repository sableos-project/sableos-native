import QtQuick

// InputContext over a field whose text ends at the caret (tst_sablewordbar).
QtObject {
    property var keyboard: null
    property rect keyboardRectangle
    property bool appsGetKeyboardRectangle: false
    property string text: ""

    function insertText(t) {
        text += t;
    }
    function replaceTextBeforeCursor(before, t) {
        if (before === "" || !text.endsWith(before))
            return false;
        text = text.slice(0, text.length - before.length) + t;
        return true;
    }
    function deleteBeforeCursor(t) {
        return replaceTextBeforeCursor(t, "");
    }
    function isWordText(t) {
        return /^[\w'-]*$/.test(t);
    }
    function wordsBeforeCursor(count) {
        const words = text.match(new RegExp("(?:\\S+\\s*){0," + count + "}$"));
        return words ? words[0] : "";
    }
}
