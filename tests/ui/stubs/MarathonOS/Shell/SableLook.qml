pragma Singleton
import QtQuick

// SableOS's look, off: these suites test Marathon's own shell. The suite in
// sable/shell/tests runs with the real one.
QtObject {
    readonly property bool on: false
    readonly property color black: "#000000"
    readonly property color raised: "#141414"
    readonly property color line: "#262626"
    readonly property color muted: "#A6A6A6"
    readonly property color ink: "#FFFFFF"
    readonly property color accent: "#2E9BD6"
    readonly property string iconFont: ""
    readonly property real hairline: 1
    readonly property int framesPage: 1
    readonly property int gridColumns: 4
    readonly property int gridRows: 4
    readonly property real launcherIconSize: 34
    readonly property real labelSize: 13

    function homePage(openApps) {
        return 2;
    }

    function dp(value) {
        return value;
    }

    function glyph(appId) {
        return "";
    }
}
