import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Kinds.js" as Kinds
import "ui"
import "ui/Look.js" as Look

// A file or a folder; a picture shows itself.
ListRow {
    id: row

    property var of
    // A row on its way out has none.
    readonly property var entry: of || {
        name: "",
        path: "",
        url: "",
        isDir: false,
        size: 0,
        modified: 0,
        mimeType: ""
    }
    property bool picked: false
    property string where

    lead: 52
    title: entry?.name ?? ""
    detail: where !== "" || !entry ? where : (entry.isDir ? "" : Format.formatFileSize(entry.size) + ", ") + Kinds.dayText(entry.modified, new Date())

    Rectangle {
        width: parent.width
        height: row.contentHeight
        color: Look.accent
        opacity: 0.25
        visible: row.picked
    }
    SableIcon {
        x: 16 * row.u
        y: (row.contentHeight - height) / 2
        visible: row.picked || preview.status !== Image.Ready
        size: 24 * row.u
        name: row.picked ? "ticked" : row.entry ? Kinds.icon(row.entry) : ""
        color: row.picked ? Look.accent : Look.ink
    }
    Image {
        id: preview

        x: 10 * row.u
        y: (row.contentHeight - height) / 2
        width: 36 * row.u
        height: width
        visible: !row.picked && status === Image.Ready
        asynchronous: true
        fillMode: Image.PreserveAspectCrop
        sourceSize: Qt.size(128, 128)
        source: row.entry?.mimeType.startsWith("image/") && row.entry.size < 40000000 ? row.entry.url : ""
    }
}
