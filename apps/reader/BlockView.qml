import QtQuick
import Sailfish.Silica 1.0

// One block of a chapter: words, a picture or a rule.
Item {
    id: view

    property real u: 1
    property var block: ({})
    property var look: ({})
    property var colors: ({})
    property bool found: false // where a search or the contents led
    property real tall: Infinity // a picture is never higher
    readonly property bool title: block.kind === "title" || block.kind === "heading"
    readonly property bool picture: block.kind === "image"
    // Its lines: where the first is, and how high each.
    readonly property real firstLine: words.y
    readonly property real lineStep: words.visible && words.lineCount > 0 ? words.height / words.lineCount : 0
    readonly property int lines: words.visible ? words.lineCount : 0
    readonly property real side: (block.kind === "quote" ? 40 : 20) * u
    readonly property real size: (look.size || 18) * (block.kind === "title" ? 1.45 : block.kind === "heading" ? 1.2 : block.kind === "code" ? 0.85 : 1) * u

    height: picture ? image.height + (image.height > 0 ? 24 * u : 0) : block.kind === "rule" ? 36 * u : words.height + (title ? 26 : 12) * u

    Rectangle {
        width: 3 * view.u
        height: words.height
        y: words.y
        color: "#2E9BD6"
        visible: view.found && !view.picture
    }
    Text {
        id: words

        objectName: "words"
        x: view.side
        y: (view.title ? 14 : 0) * view.u
        width: view.width - 2 * x
        visible: !view.picture && view.block.kind !== "rule"
        text: visible ? view.block.text || "" : ""
        textFormat: Text.StyledText
        wrapMode: Text.Wrap
        lineHeight: view.title ? 1.15 : view.look.spacing || 1.35
        horizontalAlignment: view.title ? Text.AlignLeft : view.look.justify && view.block.kind === "text" ? Text.AlignJustify : Text.AlignLeft
        color: view.block.kind === "quote" ? view.colors.soft : view.colors.ink
        font.family: view.block.kind === "code" ? "JetBrains Mono" : view.look.font === "sans" ? Theme.fontFamily : "Noto Serif"
        font.pixelSize: view.size
        font.weight: view.title ? Font.DemiBold : Font.Normal
    }
    Image {
        id: image

        readonly property real ratio: view.block.width > 0 ? view.block.height / view.block.width : implicitWidth > 0 ? implicitHeight / implicitWidth : 0
        // As large as it is in the book, never larger than the page.
        readonly property real natural: view.block.width > 0 ? view.block.width * view.u * 0.75 : implicitWidth

        anchors.horizontalCenter: parent.horizontalCenter
        y: 12 * view.u
        visible: view.picture
        width: view.picture ? Math.min(view.width - 2 * view.side, Math.max(natural, 24 * view.u), ratio > 0 ? view.tall / ratio : Infinity) : 0
        height: width * ratio
        source: view.picture && view.block.image ? "file://" + view.block.image : ""
        sourceSize.width: view.block.width > 0 && width > 0 ? Math.ceil(Math.min(width, view.block.width)) : 0
        asynchronous: true
    }
    Rectangle {
        anchors.centerIn: parent
        width: 80 * view.u
        height: 1
        color: view.colors.soft || "gray"
        visible: view.block.kind === "rule"
    }
}
