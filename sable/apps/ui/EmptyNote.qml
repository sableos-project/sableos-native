import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// Why a page is empty, and what fills it.
Column {
    id: note

    property real u: 1
    property string title
    property string text

    objectName: "empty"
    anchors.centerIn: parent
    width: parent.width - 56 * u
    spacing: 6 * u

    Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: note.title
        wrapMode: Text.Wrap
        color: Look.ink
        font.family: Theme.fontFamily
        font.pixelSize: 18 * note.u
    }
    Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: note.text
        wrapMode: Text.Wrap
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 15 * note.u
    }
}
