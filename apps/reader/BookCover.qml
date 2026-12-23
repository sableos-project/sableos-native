import QtQuick
import "sable/ui/Look.js" as Look

// A book's cover, or its title on a plain one.
Rectangle {
    id: cover

    property real u: 1
    property var book: ({})
    // The same colour each time, out of a few that go together.
    readonly property int tint: Array.from(book.title || "").reduce((sum, c) => sum + c.charCodeAt(0), 0)

    color: ["#1F4E6B", "#5B3A29", "#2F5D3A", "#5A2A46", "#3D3D5C"][tint % 5]
    clip: true

    Text {
        anchors.fill: parent
        anchors.margins: 4 * cover.u
        visible: picture.status !== Image.Ready
        text: cover.book.title || ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        color: Look.ink
        font.family: "Noto Serif"
        font.pixelSize: 9 * cover.u
    }
    Image {
        id: picture

        anchors.fill: parent
        source: /^https?:/.test(cover.book.cover || "") ? cover.book.cover : cover.book.cover ? "file://" + cover.book.cover : ""
        sourceSize.width: Math.ceil(width)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
    }
}
