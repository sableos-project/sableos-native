pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Kinds.js" as Kinds
import "ui"

// What is known of a file.
SablePage {
    id: page

    property var entry

    objectName: "aboutPage"

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.entry.name
    }
    Column {
        anchors.top: heading.bottom
        width: parent.width

        Repeater {
            model: [[qsTr("Where"), Kinds.folderOf(page.entry.path)], [qsTr("Kind"), page.entry.isDir ? qsTr("Folder") : page.entry.mimeType], [qsTr("Size"), page.entry.isDir ? "" : Format.formatFileSize(page.entry.size)], [qsTr("Changed"), new Date(page.entry.modified).toLocaleString(Qt.locale(), Locale.LongFormat)]].filter(r => r[1] !== "")

            ListRow {
                required property var modelData

                width: page.width
                u: page.u
                title: modelData[1]
                detail: modelData[0]
                enabled: false
            }
        }
    }
}
