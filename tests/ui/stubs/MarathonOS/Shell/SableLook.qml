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
    readonly property int barIconSize: 22
    readonly property real barTextSize: 16
    readonly property real barClockSize: 19
    readonly property color outline: "#4D4D4D"
    readonly property color alert: "#FF5C52"
    readonly property color call: "#00B800"
    readonly property color danger: "#D60000"
    readonly property var prioritySenders: []
    readonly property var soundProfile: ({
            id: "normal",
            glyph: "speaker-low",
            name: qsTr("Normal")
        })
    property int profilesAsked: 0

    function senderKey(appId, title) {
        return "";
    }

    function isPriority(appId, title) {
        return false;
    }

    function setPriority(appId, title, on) {
    }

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
