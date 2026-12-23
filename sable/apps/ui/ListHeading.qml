import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// The line over a group of rows: a day, a letter.
Rectangle {
    id: heading

    property real u: 1
    property string text

    width: ListView.view ? ListView.view.width : 0
    height: 26 * u
    color: Look.heading

    Text {
        objectName: "headingText"
        x: 16 * heading.u
        anchors.verticalCenter: parent.verticalCenter
        text: heading.text
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 13 * heading.u
        font.weight: Font.DemiBold
        Accessible.role: Accessible.Heading
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Look.line
    }
}
