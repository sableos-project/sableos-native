import QtQuick
import Sailfish.Silica 1.0
import "Media.js" as Media
import "ui"
import "ui/Look.js" as Look

// What is playing, as large as the square screen allows: its picture beside
// its words, how far it is, and the controls.
SablePage {
    id: page

    property var music
    property var center
    readonly property var player: music.player
    readonly property var track: player.currentTrack
    readonly property bool podcast: track !== null && track.podcast !== undefined
    readonly property bool book: podcast && track.podcast.book

    objectName: "playingPage"
    steps: true
    onStatusChanged: if (status === PageStatus.Active)
        page.forceActiveFocus()

    function act(id) {
        switch (id) {
        case "previous":
        case "next":
            return center.step(id === "next");
        case "toggle":
            return player.toggle();
        case "shuffle":
            player.shuffle = !player.shuffle;
            return;
        case "repeat":
            return player.cycleRepeat();
        case "speed":
            return center.podcasts.pickSpeed(menu, track.podcast.feed);
        case "menu":
            return menu.show(track ? track.title : qsTr("Now playing"), (book ? [
                    {
                        icon: "contents",
                        name: qsTr("Chapters"),
                        key: "C",
                        act: () => act("chapters")
                    }
                ] : []).concat(podcast ? center.podcasts.menuItems(menu, track.podcast.feed) : [
                {
                    icon: "moon",
                    name: qsTr("Sleep timer"),
                    key: "T",
                    act: () => center.podcasts.pickSleep(menu)
                }
            ]).concat([
                {
                    icon: "equalizer",
                    name: qsTr("Sound"),
                    key: "E",
                    act: () => act("sound")
                }
            ]));
        case "chapters":
            return pageStack.push(Qt.resolvedUrl("ShowPage.qml"), {
                podcasts: center.podcasts,
                feed: track.podcast.feed,
                name: track.artist,
                book: true
            });
        case "sound":
            center.sound.reload();
            return pageStack.push(Qt.resolvedUrl("SoundPage.qml"), {
                sound: center.sound
            });
        }
    }

    function skip(seconds) {
        player.seek(Math.max(0, Math.min(player.duration, player.position + seconds * 1000)));
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Space:
        case Qt.Key_Return:
        case Qt.Key_Enter:
            act("toggle");
            return true;
        case Qt.Key_Left:
        case Qt.Key_Right:
            if (podcast)
                center.podcasts.step(event.key === Qt.Key_Right);
            else
                skip(event.key === Qt.Key_Right ? 10 : -10);
            return true;
        case Qt.Key_N:
        case Qt.Key_K:
            book ? center.podcasts.chapter(1) : act("next");
            return true;
        case Qt.Key_P:
        case Qt.Key_J:
            book ? center.podcasts.chapter(-1) : act("previous");
            return true;
        case Qt.Key_S:
            act(podcast ? "speed" : "shuffle");
            return true;
        case Qt.Key_R:
            act("repeat");
            return true;
        case Qt.Key_F:
            if (track && !podcast)
                center.star("song", track);
            return true;
        case Qt.Key_C:
            if (book)
                act("chapters");
            return true;
        case Qt.Key_E:
            act("sound");
            return true;
        case Qt.Key_T:
            center.podcasts.pickSleep(menu);
            return true;
        case Qt.Key_Menu:
            act("menu");
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Now playing")
        note: page.center.podcasts.sleepAt > 0 ? qsTr("Stops in %1 min").arg(page.center.podcasts.sleepLeft) : page.center.podcasts.sleepAtEnd ? qsTr("Stops when this is over") : ""
        icon: page.center.sound.kind
        iconName: qsTr("Sound")
        onIconClicked: page.act("sound")
    }
    Item {
        anchors {
            top: title.bottom
            bottom: progress.top
        }
        width: parent.width

        Rectangle {
            id: picture

            x: 16 * page.u
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(150 * page.u, parent.height - 16 * page.u)
            height: width
            color: Look.raised

            SableIcon {
                anchors.centerIn: parent
                name: page.book ? "books" : page.podcast ? "podcast" : "music"
                size: 64 * page.u
                color: Look.accent
                visible: art.status !== Image.Ready
            }
            Image {
                id: art

                anchors.fill: parent
                source: page.player.artUrl
                sourceSize: Qt.size(400, 400)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
            }
        }
        Column {
            anchors {
                left: picture.right
                leftMargin: 16 * page.u
                right: parent.right
                rightMargin: 16 * page.u
                verticalCenter: parent.verticalCenter
            }
            spacing: 5 * page.u

            Text {
                objectName: "playingTitle"
                width: parent.width
                text: page.track ? page.track.title : qsTr("Nothing playing")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 4
                elide: Text.ElideRight
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 21 * page.u
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                text: page.track ? page.track.artist : ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 16 * page.u
            }
            Text {
                width: parent.width
                text: page.track ? page.track.album : ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * page.u
            }
        }
    }
    MouseArea {
        id: progress

        readonly property real share: page.player.duration > 0 ? Math.min(1, page.player.position / page.player.duration) : 0

        objectName: "progress"
        anchors {
            bottom: hint.top
            bottomMargin: 4 * page.u
        }
        x: 16 * page.u
        width: parent.width - 2 * x
        height: 46 * page.u
        preventStealing: true
        onReleased: mouse => page.player.seek(Math.max(0, Math.min(1, mouse.x / width)) * page.player.duration)

        Rectangle {
            y: 10 * page.u
            width: parent.width
            height: 4 * page.u
            radius: height / 2
            color: Look.outline

            Rectangle {
                width: parent.width * progress.share
                height: parent.height
                radius: height / 2
                color: Look.accent
            }
            Rectangle {
                x: parent.width * progress.share - width / 2
                anchors.verticalCenter: parent.verticalCenter
                width: 14 * page.u
                height: width
                radius: width / 2
                color: Look.ink
            }
        }
        Text {
            anchors.bottom: parent.bottom
            text: Media.duration(page.player.position / 1000)
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * page.u
        }
        Text {
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            text: Media.duration(page.player.duration / 1000)
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * page.u
        }
    }
    Text {
        id: hint

        anchors {
            bottom: bar.top
            bottomMargin: 4 * page.u
        }
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: page.book ? qsTr("Space pause · N/P chapter · C chapters · Left/Right skip · S speed · T sleep") : page.podcast ? qsTr("Space pause · Left/Right skip · S speed · T sleep timer") : qsTr("Space pause · N/P song · Left/Right 10 s · F star · E sound")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [page.podcast ? {
                id: "speed",
                icon: "speed",
                name: page.center.podcasts.speed + "×",
                on: page.center.podcasts.speed !== 1
            } : {
                id: "shuffle",
                icon: "shuffle",
                name: qsTr("Shuffle"),
                on: page.player.shuffle
            },
            {
                id: "previous",
                icon: "previous",
                name: page.podcast ? page.center.podcasts.backName : qsTr("Previous")
            },
            {
                id: "toggle",
                icon: page.player.playing ? "pause" : "play",
                name: page.player.playing ? qsTr("Pause") : qsTr("Play"),
                main: true
            },
            {
                id: "next",
                icon: "next",
                name: page.podcast ? page.center.podcasts.onwardName : qsTr("Next")
            },
            page.book ? {
                id: "chapters",
                icon: "contents",
                name: qsTr("Chapters")
            } : page.podcast ? {
                id: "sound",
                icon: "equalizer",
                name: qsTr("Sound")
            } : {
                id: "repeat",
                icon: "repeat",
                name: page.player.repeatMode === "one" ? qsTr("This song") : page.player.repeatMode === "all" ? qsTr("All songs") : qsTr("Repeat"),
                on: page.player.repeatMode !== "off"
            }]
        onPicked: id => page.act(id)
    }
}
