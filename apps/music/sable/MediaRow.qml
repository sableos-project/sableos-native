pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import MarathonOS.Music 1.0 as Native
import "../Library.js" as Library
import "Look.js" as Look
import "Media.js" as Media
import "ui"

// One row of any Media list: a song, an album, a playlist, an FM or online
// station, or a recording. The focused row is filled with the accent.
M.ListItem {
    id: row

    property real u: 1
    property var center
    required property var modelData // { kind, item }
    readonly property string kind: modelData.kind
    readonly property var item: modelData.item
    readonly property bool station: kind === "station"
    readonly property bool fm: station && Media.isFm(item)
    readonly property bool current: center.isCurrent(kind, item)
    // The focus, or the finger, is on it.
    readonly property bool lit: activeFocus || highlighted
    readonly property bool starrable: station || kind === "song" || kind === "playlist"
    readonly property bool starred: starrable && center.isStarred(kind, item)
    readonly property int preset: fm ? Media.presetOf(center.presets, Media.khz(item)) : 0

    signal starToggled

    readonly property string title: {
        switch (kind) {
        case "station":
            return center.stationName(item);
        case "recording":
            return item.info.station || qsTr("FM recording");
        case "song":
            return item.title;
        default:
            return item.name;
        }
    }
    readonly property string detail: {
        switch (kind) {
        case "station":
            return Media.joined([center.stationDetail(item), preset > 0 ? qsTr("Preset %1").arg(preset) : ""]);
        case "add":
            return qsTr("Or type a title, to find a free one at LibriVox");
        case "show":
            return item.fault || item.author || "";
        case "recording":
            return center.recordingDate(item.info);
        case "song":
            return Media.joined([item.artist, item.album]);
        case "album":
            return item.artist || qsTr("Several artists");
        case "artist":
            return item.albumCount === 1 ? qsTr("1 album") : qsTr("%1 albums").arg(item.albumCount);
        case "playlist":
            return item.paths.length === 1 ? qsTr("1 song") : qsTr("%1 songs").arg(item.paths.length);
        }
        return "";
    }
    readonly property string trailing: {
        switch (kind) {
        case "song":
            return Media.duration(item.duration);
        case "recording":
            return Media.duration(item.track.duration);
        case "show":
            if (item.book && !item.follow)
                return item.new === 0 ? qsTr("Heard") : item.part > 0 ? Math.max(1, Math.round(item.part * 100)) + "%" : "";
            return item.follow ? item.book ? qsTr("Add") : qsTr("Follow") : item.new > 0 ? qsTr("%1 new").arg(item.new) : "";
        case "album":
        case "artist":
            return item.trackCount === 1 ? qsTr("1 song") : qsTr("%1 songs").arg(item.trackCount);
        }
        return "";
    }

    contentHeight: 50 * u
    highlightedColor: "transparent"
    Accessible.name: Media.joined([fm ? qsTr("FM %1").arg(Media.mhz(Media.khz(item))) : station ? qsTr("Online") : "", title, detail, current ? qsTr("playing") : ""])

    Rectangle {
        width: parent.width
        height: row.contentHeight
        color: row.lit ? Look.accent : Look.black
        z: -1
    }
    Rectangle {
        y: row.contentHeight - 1
        width: parent.width
        height: 1
        color: Look.line
        visible: !row.lit
    }

    // The frequency of a station on FM; a picture or an icon for the rest.
    Text {
        id: frequency

        readonly property string mhz: row.fm ? Media.mhz(Media.khz(row.item)) : row.kind === "recording" ? row.item.info.mhz : ""

        objectName: "frequency"
        x: 14 * row.u
        width: 50 * row.u
        anchors.verticalCenter: parent.verticalCenter
        horizontalAlignment: Text.AlignRight
        visible: mhz !== ""
        text: mhz
        color: row.current && !row.lit ? Look.accent : Look.ink
        font.family: Theme.fontFamily
        font.pixelSize: 21 * row.u
        font.weight: Font.Light
    }
    Rectangle {
        id: tile

        x: 14 * row.u
        width: 36 * row.u
        height: width
        anchors.verticalCenter: parent.verticalCenter
        visible: !frequency.visible
        color: row.lit ? "transparent" : Look.raised
        border.width: 1
        border.color: row.lit ? Look.ink : Look.line

        MediaIcon {
            anchors.centerIn: parent
            visible: art.status !== Image.Ready && row.kind !== "show" && row.kind !== "add"
            name: row.station ? "online" : row.kind === "playlist" ? "playlist" : row.kind === "recording" ? "record" : "song"
            size: 21 * row.u
            color: row.lit ? Look.ink : Look.accent
        }
        SableIcon {
            anchors.centerIn: parent
            visible: art.status !== Image.Ready && (row.kind === "show" || row.kind === "add")
            name: row.kind === "add" ? "add" : row.item.book ? "books" : "podcast"
            size: 21 * row.u
            color: row.lit ? Look.ink : Look.accent
        }
        Image {
            id: art

            anchors.fill: parent
            anchors.margins: 1
            asynchronous: true
            sourceSize: Qt.size(96, 96)
            fillMode: Image.PreserveAspectCrop
            source: {
                if (row.station)
                    return /^https?:/.test(row.item.favicon || "") ? row.item.favicon : "";
                if (row.kind === "show")
                    return row.item.art || (row.item.file ? Native.Artwork.art(row.item.file) : "");
                if (row.kind === "song")
                    return Native.Artwork.art(row.item.path);
                if (row.kind === "album") {
                    const first = Library.albumTracks(row.center.music.tracks, row.item.name)[0];
                    return first ? Native.Artwork.art(first.path) : "";
                }
                return "";
            }
        }
    }

    Column {
        anchors {
            left: parent.left
            leftMargin: (frequency.visible ? 78 : 62) * row.u
            right: end.left
            rightMargin: 6 * row.u
            verticalCenter: parent.verticalCenter
        }

        Text {
            objectName: "title"
            width: parent.width
            text: row.title
            elide: Text.ElideRight
            textFormat: Text.PlainText
            color: row.current && !row.lit ? Look.accent : Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 16 * row.u
            font.weight: Font.DemiBold
        }
        Text {
            objectName: "detail"
            width: parent.width
            visible: text !== ""
            text: row.detail
            elide: Text.ElideRight
            textFormat: Text.PlainText
            color: row.lit ? Look.ink : Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * row.u
        }
    }

    Row {
        id: end

        anchors {
            right: parent.right
            rightMargin: 14 * row.u
            verticalCenter: parent.verticalCenter
        }
        spacing: 8 * row.u

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: text !== ""
            text: row.trailing
            color: row.lit ? Look.ink : Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * row.u
        }
        KindMark {
            anchors.verticalCenter: parent.verticalCenter
            u: row.u
            kind: row.station ? (row.fm ? "fm" : "online") : ""
            inverted: row.lit
        }
        MouseArea {
            objectName: "star"
            anchors.verticalCenter: parent.verticalCenter
            visible: row.starrable && (row.station || row.starred)
            width: 34 * row.u
            height: row.contentHeight
            onClicked: row.starToggled()
            Accessible.role: Accessible.CheckBox
            Accessible.name: qsTr("Favourite")
            Accessible.checked: row.starred
            Accessible.onPressAction: clicked(null)

            MediaIcon {
                anchors.centerIn: parent
                name: "favourite"
                size: 23 * row.u
                filled: row.starred
                color: row.lit ? Look.ink : row.starred ? Look.accent : Look.muted
            }
        }
    }
}
