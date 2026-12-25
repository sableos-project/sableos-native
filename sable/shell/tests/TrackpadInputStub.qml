pragma Singleton
import QtQml

QtObject {
    property bool available: false
    property bool active: false
    property bool navigation: false
    property bool inField: true

    signal keyTyped
    signal suggestionSwiped(int third)
    signal wordSwiped

    function typing() {
        return inField;
    }
}
