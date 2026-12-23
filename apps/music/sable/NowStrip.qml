import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look
import "Media.js" as Media

// What is playing, over the controls: FM or online first, then its words.
MouseArea {
    id: strip

    property real u: 1
    property var center
    readonly property var now: center.now

    objectName: "nowStrip"
    visible: now.kind !== ""
    height: visible ? 40 * u : 0
    Accessible.role: Accessible.Button
    Accessible.name: qsTr("Now playing: %1, %2").arg(now.title).arg(now.detail)
    Accessible.onPressAction: clicked(null)

    Rectangle {
        anchors.fill: parent
        color: strip.pressed ? Look.line : Look.raised
    }
    // How far the song is.
    Rectangle {
        readonly property var player: strip.center.music.player

        visible: strip.center.source === "song" && player.duration > 0
        height: 2 * strip.u
        width: visible ? parent.width * Math.min(1, player.position / player.duration) : 0
        color: Look.accent
    }
    KindMark {
        id: mark

        x: 14 * strip.u
        anchors.verticalCenter: parent.verticalCenter
        u: strip.u
        kind: strip.now.kind
    }
    Column {
        anchors {
            left: mark.visible ? mark.right : parent.left
            leftMargin: mark.visible ? 10 * strip.u : 14 * strip.u
            right: time.left
            rightMargin: 8 * strip.u
            verticalCenter: parent.verticalCenter
        }

        Text {
            objectName: "nowTitle"
            width: parent.width
            text: strip.now.title
            elide: Text.ElideRight
            textFormat: Text.PlainText
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 15 * strip.u
            font.weight: Font.DemiBold
        }
        Text {
            objectName: "nowDetail"
            width: parent.width
            text: strip.now.detail
            elide: Text.ElideRight
            textFormat: Text.PlainText
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 12 * strip.u
        }
    }
    Text {
        id: time

        anchors {
            right: parent.right
            rightMargin: 14 * strip.u
            verticalCenter: parent.verticalCenter
        }
        text: strip.center.source === "song" ? Media.duration(strip.center.music.player.position / 1000) : strip.center.playing ? qsTr("LIVE") : ""
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * strip.u
    }
}
