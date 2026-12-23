import QtQuick
import Sailfish.Silica 1.0
import "../Phone.js" as Phone
import "ui"
import "ui/Look.js" as Look

// A conversation or a person to write to: initials, who, and the last words.
ListRow {
    id: row

    property string name
    property bool pinned: false
    property bool unread: false

    title: name
    lead: 70
    strong: unread
    trailingColor: unread ? Look.accent : Look.muted

    Rectangle {
        width: 3 * row.u
        height: row.contentHeight
        color: Look.accent
        visible: row.unread
    }
    Rectangle {
        x: 16 * row.u
        y: (row.contentHeight - height) / 2
        width: 42 * row.u
        height: width
        radius: 4 * row.u
        color: Look.line

        Text {
            anchors.centerIn: parent
            text: /[^\d\s()+-]/.test(row.name) ? Phone.initials(row.name) : "#"
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 16 * row.u
        }
        SableIcon {
            objectName: "pinned"
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: -5 * row.u
            visible: row.pinned
            name: "pin"
            size: 17 * row.u
            color: Look.accent
        }
    }
}
