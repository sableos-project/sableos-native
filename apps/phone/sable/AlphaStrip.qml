pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "ui/Look.js" as Look

// A to Z and # down the right edge. A finger on it, or sliding along it, goes
// to the letter under it, shown large beside the strip.
MouseArea {
    id: strip

    property real u: 1
    property var starts: ({}) // { letter: row }
    property string current
    readonly property var letters: "ABCDEFGHIJKLMNOPQRSTUVWXYZ#".split("")
    property string touched

    signal picked(string letter)

    function _touch(y) {
        const i = Math.max(0, Math.min(letters.length - 1, Math.floor(y / height * letters.length)));
        if (touched === letters[i])
            return;
        touched = letters[i];
        picked(touched);
    }

    width: 28 * u
    preventStealing: true
    onPressed: mouse => _touch(mouse.y)
    onPositionChanged: mouse => _touch(mouse.y)
    onReleased: touched = ""
    onCanceled: touched = ""
    Accessible.role: Accessible.ScrollBar
    Accessible.name: qsTr("A to Z")

    Repeater {
        model: strip.letters

        Text {
            required property string modelData
            required property int index

            anchors.horizontalCenter: strip.horizontalCenter
            y: index * strip.height / strip.letters.length
            height: strip.height / strip.letters.length
            verticalAlignment: Text.AlignVCenter
            text: modelData
            color: modelData === (strip.touched || strip.current) ? Look.accent : strip.starts[modelData] !== undefined ? Look.ink : Look.outline
            font.family: Theme.fontFamily
            font.pixelSize: Math.min(13 * strip.u, height * 1.02)
            font.weight: Font.DemiBold
        }
    }
    Rectangle {
        objectName: "bubble"
        anchors.right: parent.left
        anchors.rightMargin: 14 * strip.u
        anchors.verticalCenter: parent.verticalCenter
        width: 72 * strip.u
        height: width
        color: Look.accent
        visible: strip.touched !== ""

        Text {
            anchors.centerIn: parent
            text: strip.touched
            color: Look.black
            font.family: Theme.fontFamily
            font.pixelSize: 44 * strip.u
        }
    }
}
