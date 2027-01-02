pragma Singleton
import QtQml

// As the Rust: every turnScreenOn re-asserts the panel; screenOn changes only on an edge.
QtObject {
    property real dim: 1
    property bool screenOn: true
    property real brightness: 0.6
    property bool autoBrightness: true
    function setBrightness(level) {
        brightness = level;
    }
    property bool nightshade: false
    property bool lightAvailable: true
    property bool rotationAvailable: true
    property bool rotationLocked: false
    property string orientation: "portrait"
    property bool rotationWanted: false
    function setRotationWanted(wanted) {
        rotationWanted = wanted;
    }
    property int androidRotation: 0
    function setAndroidRotation(rotation) {
        androidRotation = rotation;
    }
    property var offReasons: []
    // E-paper: as display.rs, with what the shell asked of the panel.
    property bool refreshControls: false
    property bool sleepScreen: false
    property bool sleepScreenUpdate: false
    property bool proximityBlanked: false
    property int sleepScreenRedraws: 0
    function redrawSleepScreen() {
        sleepScreenRedraws++;
    }
    property string refreshMode: "quality"
    property string restingRefreshMode: "quality"
    property bool autoClear: true
    property int fullRefreshes: 0
    property int replacements: 0
    function fullRefresh() {
        fullRefreshes++;
    }
    function contentReplaced() {
        replacements++;
    }
    signal screenStateChanged(bool on)
    function turnScreenOn() {
        sleepScreen = false;
        screenOn = true;
        screenStateChanged(true);
    }
    function turnScreenOff(reason) {
        offReasons = offReasons.concat([reason]);
        screenOn = false;
        screenStateChanged(false);
    }
    function forceScreenOn() {
        screenOn = true;
        screenStateChanged(true);
        screenOnChanged();
    }
}
