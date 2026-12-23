pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Media.js" as Media
import "ui"
import "ui/Look.js" as Look

// A show's episodes, or with no feed the new ones of all shows; or an
// audiobook's chapters.
SablePage {
    id: page

    property var podcasts
    property string feed
    property string name
    property bool book: false
    // Of the owner's own files: they are not deleted here.
    readonly property bool own: feed.startsWith("folder:")
    property var episodes: []
    property bool loaded: false
    readonly property var current: list.currentIndex >= 0 ? episodes[list.currentIndex] || null : null

    objectName: "showPage"
    onStatusChanged: if (status === PageStatus.Active) {
        load();
        if (!list.activeFocus)
            page.forceActiveFocus();
    }

    function load() {
        podcasts.episodes(feed, list => {
            const had = current;
            const first = !loaded;
            episodes = list;
            loaded = true;
            // In a book, where one is.
            if (book && first)
                select(upNext());
            else if (had)
                select(list.findIndex(e => e.id === had.id));
        });
    }

    // The chapter to go on with: the first not heard.
    function upNext() {
        return Math.max(0, episodes.findIndex(e => !e.heard));
    }

    function select(index) {
        if (index < 0 || index >= list.count)
            return;
        list.currentIndex = index;
        list.positionViewAtIndex(index, ListView.Contain);
        list.forceLayout();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    // Into the list first, then along it.
    function step(by) {
        const inside = list.currentItem && list.currentItem.activeFocus;
        select(Math.max(0, Math.min(list.count - 1, list.currentIndex + (inside ? by : 0))));
    }

    function mark(episode) {
        podcasts.keep(episode, 0, 0, !episode.heard, load);
    }

    function swap(episode) {
        if (episode.file !== "" || episode.saving >= 0)
            podcasts.drop(episode);
        else
            podcasts.save(episode);
    }

    function notes(episode) {
        pageStack.push(Qt.resolvedUrl("NotesPage.qml"), {
            page: page,
            episode: episode
        });
    }

    function play(episode) {
        if (book)
            podcasts.play(episode, episodes);
        else
            podcasts.play(episode);
    }

    function isPlaying(episode) {
        const track = podcasts.track;
        return track !== null && track.podcast.id === episode.id && track.podcast.feed === episode.feed;
    }

    function options(episode) {
        const items = episode ? [
            {
                icon: isPlaying(episode) && podcasts.playing ? "pause" : "play",
                name: isPlaying(episode) && podcasts.playing ? qsTr("Pause") : qsTr("Play"),
                key: "Enter",
                act: () => play(episode)
            },
            own ? null : {
                icon: episode.file !== "" ? "delete" : episode.saving >= 0 ? "stop" : "download",
                name: episode.file !== "" ? qsTr("Delete from phone") : episode.saving >= 0 ? qsTr("Stop saving") : qsTr("Save on phone"),
                key: "D",
                act: () => swap(episode)
            },
            {
                icon: "check",
                name: episode.heard ? qsTr("Mark as new") : qsTr("Mark as heard"),
                key: "H",
                act: () => mark(episode)
            },
            own ? null : {
                icon: "contents",
                name: book ? qsTr("About this chapter") : qsTr("About this episode"),
                key: "I",
                act: () => notes(episode)
            }] : [];
        menu.show(episode ? episode.title : name, items.concat([
            {
                icon: "speed",
                name: qsTr("Speed: %1×").arg(podcasts.speed),
                key: "S",
                act: () => podcasts.stepSpeed(podcasts.speed >= 2 ? -5 : 1)
            },
            book ? null : {
                icon: "refresh",
                name: qsTr("Look for new episodes"),
                key: "R",
                act: () => podcasts.refresh(true)
            }, feed !== "" && !own ? {
                icon: "close",
                name: book ? qsTr("Remove this book") : qsTr("Stop following"),
                act: leave
            } : null]));
    }

    function leave() {
        const podcasts = page.podcasts;
        const feed = page.feed;
        Remorse.popupAction(page, book ? qsTr("Removing the book") : qsTr("No longer following"), () => {
            podcasts.leave(feed);
            if (page.status === PageStatus.Active)
                pageStack.pop();
        });
    }

    function detail(episode) {
        const parts = [!book && episode.date > 0 ? Qt.formatDate(new Date(episode.date * 1000), "d MMM") : ""];
        if (feed === "")
            parts.unshift(episode.show);
        if (episode.saving >= 0)
            parts.push(qsTr("saving %1%").arg(episode.saving));
        else if (episode.file !== "" && !own)
            parts.push(qsTr("on phone"));
        return Media.joined(parts);
    }

    function trailing(episode) {
        if (episode.heard)
            return qsTr("Heard");
        if (episode.place > 0 && episode.length > 0)
            return qsTr("%1 min left").arg(Media.minutes(episode.length - episode.place));
        return episode.length > 0 ? qsTr("%1 min").arg(Media.minutes(episode.length)) : "";
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Up:
            step(event.key === Qt.Key_Down ? 1 : -1);
            return true;
        case Qt.Key_Menu:
        case Qt.Key_M:
            options(current);
            return true;
        case Qt.Key_Space:
            if (podcasts.track)
                podcasts.player.toggle();
            else if (episodes.length > 0)
                play(current || episodes[book ? upNext() : 0]);
            return true;
        case Qt.Key_Left:
            podcasts.skip(-15);
            return true;
        case Qt.Key_Right:
            podcasts.skip(30);
            return true;
        case Qt.Key_S:
            podcasts.stepSpeed(event.modifiers & Qt.ShiftModifier ? -1 : 1);
            return true;
        case Qt.Key_R:
            if (!book)
                podcasts.refresh(true);
            return true;
        }
        if (!current || event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_D:
            if (!own)
                swap(current);
            return true;
        case Qt.Key_H:
            mark(current);
            return true;
        case Qt.Key_I:
            if (!own)
                notes(current);
            return true;
        }
        return false;
    }

    Connections {
        target: page.podcasts

        function onChanged() {
            page.load();
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.name
        note: page.podcasts.busy ? qsTr("Looking…") : page.podcasts.speed !== 1 ? page.podcasts.speed + "×" : ""
        icon: "menu"
        iconName: qsTr("Menu")
        onIconClicked: page.options(null)
    }
    ListView {
        id: list

        objectName: "episodes"
        anchors {
            top: title.bottom
            bottom: hint.top
        }
        width: parent.width
        clip: true
        currentIndex: -1
        keyNavigationEnabled: false
        highlightMoveDuration: 0
        model: page.episodes
        delegate: ListRow {
            id: row

            required property var modelData
            required property int index

            objectName: "episodeRow"
            width: list.width
            u: page.u
            strong: !modelData.heard
            title: modelData.title
            titleColor: page.isPlaying(modelData) ? Look.accent : modelData.heard ? Look.muted : Look.ink
            detail: page.detail(modelData)
            trailing: page.trailing(modelData)
            onClicked: {
                list.currentIndex = index;
                page.play(modelData);
            }
            onMenuRequested: {
                list.currentIndex = index;
                page.options(modelData);
            }

            Rectangle {
                y: row.contentHeight - height
                width: row.modelData.length > 0 ? row.width * Math.min(1, row.modelData.place / row.modelData.length) : 0
                height: 2 * page.u
                color: Look.accent
            }
        }
        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: page.loaded && page.episodes.length === 0
        title: page.feed === "" ? qsTr("All heard") : qsTr("No episodes")
    }
    Text {
        id: hint

        anchors.bottom: parent.bottom
        width: parent.width
        height: 24 * page.u
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: page.own ? qsTr("Enter play · H heard · Left/Right skip · S speed") : qsTr("Enter play · D save · H heard · I about · Left/Right skip · S speed")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }
}
