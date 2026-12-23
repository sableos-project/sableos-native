import QtQuick
import "ui"
import "ui/Look.js" as Look

// A message in a list: who from, when, what about and how it starts.
ListRow {
    id: row

    property bool unread: false
    property bool attachment: false

    strong: unread
    detailColor: unread ? Look.ink : Look.muted
    trailingColor: unread ? Look.accent : Look.muted
    tail: attachment ? 40 : 16

    Rectangle {
        objectName: "unreadBar"
        width: 3 * row.u
        height: row.contentHeight
        color: Look.accent
        visible: row.unread
    }
    SableIcon {
        objectName: "attachmentMark"
        anchors.right: parent.right
        anchors.rightMargin: 14 * row.u
        y: (row.contentHeight - height) / 2
        visible: row.attachment
        name: "attach"
        size: 18 * row.u
        color: Look.muted
    }
}
