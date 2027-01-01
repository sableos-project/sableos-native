pragma Singleton
import QtQml

QtObject {
    property bool available: true
    property int brightness: 0
    // The last state shown, null while it is dark.
    property var shown: null
    // How often it went dark: each is a second or so to light it again.
    property int hidden: 0
    signal touched(string what)
    signal failed

    function show(state) {
        shown = JSON.parse(state);
    }
    function hide() {
        shown = null;
        hidden++;
    }
    function setBrightness(level) {
        brightness = level;
    }
}
