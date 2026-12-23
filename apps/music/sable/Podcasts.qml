import QtQuick
import Nemo.Configuration 1.0
import "ui"

// The shows the owner follows (org.sableos.Podcasts), their episodes as
// tracks for the player, and the place kept in the one that plays.
Item {
    id: podcasts

    property var player
    property var all: []
    readonly property var shows: all.filter(s => !s.book)
    // Audiobooks are shows too, with their chapters in order.
    readonly property var books: all.filter(s => s.book)
    property var _chapters: [] // of the book that plays
    property bool loaded: false
    property bool busy: false
    readonly property int fresh: shows.reduce((n, s) => n + s.new, 0)

    readonly property var track: player.currentTrack && player.currentTrack.podcast ? player.currentTrack : null
    readonly property bool playing: track !== null && player.playing

    property var service: Service {
        name: "Podcasts"
    }
    property var speedStore: ConfigurationValue {
        key: "/apps/music/podcastSpeed"
        // Text: with a whole number here, only whole ones are kept.
        defaultValue: "1"
    }
    readonly property real speed: Number(speedStore.value) || 1

    signal notice(string text)
    // Episodes or shows are not what they were.
    signal changed

    function _json(text) {
        try {
            return JSON.parse(text);
        } catch (e) {
            return [];
        }
    }

    function reload() {
        service.ask("Shows", "", [], json => {
            all = _json(json);
            loaded = true;
            changed();
        }, () => loaded = true);
    }

    // Looks for new episodes: `all` of them now, or those not looked at for
    // an hour.
    function refresh(all) {
        service.ask("Refresh", "b", [all], looking => {
            busy = looking;
            reload();
        });
    }

    function episodes(feed, done) {
        service.ask("Episodes", "s", [feed], json => done(_json(json)));
    }

    function search(words, done) {
        service.ask("Search", "s", [words], json => done(_json(json), ""), (name, words) => done([], reason(words)));
    }

    function searchBooks(words, done) {
        service.ask("SearchBooks", "s", [words], json => done(_json(json), ""), (name, words) => done([], reason(words)));
    }

    function follow(feed, done) {
        service.ask("Follow", "s", [feed], () => {
            reload();
            done();
        }, (name, words) => notice(qsTr("Not added: %1").arg(reason(words))));
    }

    function leave(feed) {
        if (track && track.podcast.feed === feed)
            player.media.stop();
        service.ask("Leave", "s", [feed], reload);
    }

    function save(episode) {
        service.ask("Save", "ss", [episode.feed, episode.id], () => {
            busy = true;
            changed();
        });
    }

    function drop(episode) {
        service.ask("DropFile", "ss", [episode.feed, episode.id], changed);
    }

    function keep(episode, place, length, heard, done) {
        service.ask("Keep", "ssuub", [episode.feed, episode.id, Math.round(place), Math.round(length), heard], done || (() => {}));
    }

    function reason(words) {
        return words ? String(words) : qsTr("there is no connection");
    }

    // `chapters`: a book's, which follow one another.
    function play(episode, chapters) {
        if (track && track.podcast.id === episode.id && track.podcast.feed === episode.feed)
            return player.toggle();
        _put();
        _chapters = chapters || [];
        player.playTracks([
            {
                id: -2,
                path: episode.file !== "" ? "file://" + episode.file.split("/").map(encodeURIComponent).join("/") : episode.url,
                title: episode.title,
                artist: episode.show,
                album: chapters ? qsTr("Audiobook") : qsTr("Podcast"),
                duration: episode.length,
                art: episode.art,
                podcast: {
                    feed: episode.feed,
                    id: episode.id,
                    book: chapters !== undefined
                }
            }
        ], 0);
        player.resumeAt(episode.place * 1000);
        _at = episode.place;
        _length = episode.length;
    }

    // The chapter after the one that plays, or before it.
    function chapter(by) {
        const at = _chapters.findIndex(e => track && e.id === track.podcast.id);
        const to = at < 0 ? null : _chapters[at + by];
        if (to)
            play(Object.assign({}, to, {
                place: 0
            }), _chapters);
    }

    function skip(seconds) {
        player.seek(Math.max(0, player.position + seconds * 1000));
    }

    function stepSpeed(by) {
        const speeds = [0.8, 1, 1.2, 1.5, 1.8, 2];
        const at = speeds.reduce((best, s, i) => Math.abs(s - speed) < Math.abs(speeds[best] - speed) ? i : best, 0);
        speedStore.value = String(speeds[Math.max(0, Math.min(speeds.length - 1, at + by))]);
    }

    // Where it is, in seconds. The player forgets its place when it stops,
    // so it is noted as it plays.
    property real _at: 0
    property real _length: 0

    function _note() {
        if (player.position > 0)
            _at = player.position / 1000;
        if (player.media.duration > 0)
            _length = player.media.duration / 1000;
    }

    // One that is as good as over is heard, and begins anew.
    function _put() {
        if (!track || _at <= 0)
            return;
        const over = _length > 0 && _at > _length - 20;
        keep(track.podcast, over ? 0 : _at, _length, over, changed);
    }

    onPlayingChanged: {
        if (!playing) {
            _note();
            _put();
        }
    }

    Connections {
        target: podcasts.player

        function onEnded() {
            podcasts.chapter(1);
        }
    }
    Timer {
        property int rounds: 0

        interval: 1000
        repeat: true
        running: podcasts.playing
        onTriggered: {
            podcasts._note();
            if (++rounds % 20 === 0)
                podcasts._put();
        }
    }
    // While shows are read or episodes saved.
    Timer {
        interval: 1500
        repeat: true
        running: podcasts.busy
        onTriggered: podcasts.service.ask("Busy", "", [], busy => {
            podcasts.busy = busy;
            podcasts.reload();
        }, () => podcasts.busy = false)
    }
    Binding {
        target: podcasts.player
        property: "rate"
        value: podcasts.track ? podcasts.speed : 1
    }
}
