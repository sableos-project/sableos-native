import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import "Look.js" as Look

// A row of a list: two lines with something before and after them. The
// focused row is raised, with the accent at its left edge.
M.ListItem {
    id: row

    property real u: 1
    property string title
    property string detail
    property string trailing
    property color detailColor: Look.muted
    property color trailingColor: Look.muted
    // A picture after the lines, of SableIcon's names.
    property string mark
    property bool strong: false
    property real titleSize: 17
    property color titleColor: Look.ink
    // Where the lines start and end.
    property real lead: 16
    property real tail: 16
    readonly property bool lit: activeFocus || highlighted

    signal menuRequested

    contentHeight: 56 * u
    highlightedColor: "transparent"
    openMenuOnPressAndHold: false
    onPressAndHold: menuRequested()
    Accessible.name: [title, detail, trailing].filter(t => t !== "").join(", ")

    Rectangle {
        width: parent.width
        height: row.contentHeight
        color: row.lit ? Look.raised : Look.black
        z: -1
    }
    Rectangle {
        width: 3 * row.u
        height: row.contentHeight
        color: Look.accent
        visible: row.lit
    }
    Rectangle {
        y: row.contentHeight - 1
        width: parent.width
        height: 1
        color: Look.line
    }
    Column {
        anchors {
            left: parent.left
            leftMargin: row.lead * row.u
            right: sign.visible ? sign.left : after.left
            rightMargin: 8 * row.u
        }
        y: (row.contentHeight - height) / 2

        Text {
            objectName: "title"
            width: parent.width
            text: row.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: row.titleColor
            font.family: Theme.fontFamily
            font.pixelSize: row.titleSize * row.u
            font.weight: row.strong ? Font.DemiBold : row.titleSize > 22 ? Font.Light : Font.Normal
        }
        Text {
            objectName: "detail"
            width: parent.width
            visible: text !== ""
            text: row.detail
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: row.detailColor
            font.family: Theme.fontFamily
            font.pixelSize: 14 * row.u
        }
    }
    Text {
        id: after

        objectName: "trailing"
        anchors {
            right: parent.right
            rightMargin: row.tail * row.u
        }
        y: (row.contentHeight - height) / 2
        text: row.trailing
        color: row.trailingColor
        font.family: Theme.fontFamily
        font.pixelSize: 13 * row.u
    }
    SableIcon {
        id: sign

        objectName: "mark"
        anchors {
            right: after.left
            rightMargin: (after.text !== "" ? 8 : 0) * row.u
        }
        y: (row.contentHeight - height) / 2
        visible: row.mark !== ""
        name: row.mark
        size: 24 * row.u
        color: Look.accent
    }
}
