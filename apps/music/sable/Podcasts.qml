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
    // An audiobook has its own: { feed: speed }.
    property var bookSpeeds: ConfigurationValue {
        key: "/apps/music/bookSpeeds"
        defaultValue: "{}"
    }
    // How far a step goes, in seconds: "back,on".
    property var skipStore: ConfigurationValue {
        key: "/apps/music/podcastSkips"
        defaultValue: "15,30"
    }
    readonly property var skips: {
        const kept = String(skipStore.value).split(",").map(Number);
        return kept.length === 2 && kept.every(s => s >= 5 && s <= 300) ? kept : [15, 30];
    }
    readonly property var speeds: [0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.8, 2, 2.25, 2.5, 3]
    readonly property var _own: {
        const kept = _json(bookSpeeds.value);
        return kept && !Array.isArray(kept) ? kept : {};
    }
    // Of what plays.
    readonly property real speed: speedOf(track ? track.podcast.feed : "")
    // When it stops by itself: 0, a time, or once the chapter is over.
    property double sleepAt: 0
    property bool sleepAtEnd: false
    // Whole minutes until then, for a page to show.
    property int sleepLeft: 0

    signal notice(string text)
    // Episodes or shows are not what they were.
    signal changed

    function _json(text) {
        try {
            return JSON.parse(text) || [];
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

    // Goes on with a book where it was left, or from its start once it is
    // heard; `done` says whether it has anything to play.
    function playBook(feed, done) {
        if (track && track.podcast.feed === feed) {
            if (!playing)
                player.toggle();
            return done(true);
        }
        episodes(feed, list => {
            const next = list.find(e => !e.heard) || (list.length > 0 ? Object.assign({}, list[0], {
                    place: 0
                }) : null);
            if (next)
                play(next, list);
            done(next !== null);
        });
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

    // The names of what is chosen, for buttons.
    readonly property string backName: qsTr("Back %1").arg(skips[0])
    readonly property string onwardName: qsTr("On %1").arg(skips[1])

    function step(forward) {
        skip(forward ? skips[1] : -skips[0]);
    }

    function skip(seconds) {
        player.seek(Math.max(0, player.position + seconds * 1000));
    }

    function isBook(feed) {
        return books.some(b => b.feed === feed);
    }

    function speedOf(feed) {
        return Number(_own[feed]) || Number(speedStore.value) || 1;
    }

    function setSpeed(feed, to) {
        if (!isBook(feed)) {
            speedStore.value = String(to);
            return;
        }
        const kept = Object.assign({}, _own);
        kept[feed] = to;
        // Only of the books there are.
        for (const of in kept)
            if (!isBook(of))
                delete kept[of];
        bookSpeeds.value = JSON.stringify(kept);
    }

    function stepSpeed(feed, by) {
        const now = speedOf(feed);
        const at = speeds.reduce((best, s, i) => Math.abs(s - now) < Math.abs(speeds[best] - now) ? i : best, 0);
        setSpeed(feed, speeds[Math.max(0, Math.min(speeds.length - 1, at + by))]);
    }

    // What `menu` offers for the speed of a show or book.
    function pickSpeed(menu, feed) {
        const now = speedOf(feed);
        menu.show(isBook(feed) ? qsTr("Speed of this book") : qsTr("Speed of podcasts"), speeds.map(s => ({
                    icon: s === now ? "check" : "speed",
                    name: s + "\u00D7",
                    act: () => setSpeed(feed, s)
                })));
        menu.current = Math.max(0, speeds.indexOf(now));
    }

    function pickSkips(menu) {
        const steps = [5, 10, 15, 30, 45, 60];
        const item = (s, n) => ({
                    icon: skips[n] === s ? "check" : n === 0 ? "previous" : "next",
                    name: n === 0 ? qsTr("Back %1 seconds").arg(s) : qsTr("On %1 seconds").arg(s),
                    act: () => skipStore.value = n === 0 ? s + "," + skips[1] : skips[0] + "," + s
                });
        menu.show(qsTr("Left and Right go"), steps.map(s => item(s, 0)).concat(steps.map(s => item(s, 1))));
    }

    function sleep(minutes) {
        sleepAtEnd = false;
        sleepAt = minutes > 0 ? Date.now() + minutes * 60000 : 0;
        sleepLeft = minutes;
    }

    function pickSleep(menu) {
        menu.show(sleepAt > 0 ? qsTr("Stops in %1 min").arg(sleepLeft) : sleepAtEnd ? qsTr("Stops when this is over") : qsTr("Stop playing in"), [sleepAt > 0 || sleepAtEnd ? {
                icon: "close",
                name: qsTr("Do not stop"),
                act: () => sleep(0)
            } : null, track ? {
                icon: sleepAtEnd ? "check" : "moon",
                name: track.podcast.book ? qsTr("End of the chapter") : qsTr("End of the episode"),
                act: () => {
                    sleep(0);
                    sleepAtEnd = true;
                }
            } : null].concat([5, 10, 15, 30, 45, 60].map(minutes => ({
                    icon: "timer",
                    name: qsTr("%1 minutes").arg(minutes),
                    act: () => sleep(minutes)
                }))));
    }

    // The items the pages' menus share.
    function menuItems(menu, feed) {
        return [
            {
                icon: "speed",
                name: qsTr("Speed: %1\u00D7").arg(speedOf(feed)),
                key: "S",
                act: () => pickSpeed(menu, feed)
            },
            {
                icon: "moon",
                name: sleepAt > 0 ? qsTr("Stops in %1 min").arg(sleepLeft) : sleepAtEnd ? qsTr("Stops when this is over") : qsTr("Sleep timer"),
                key: "T",
                act: () => pickSleep(menu)
            },
            {
                icon: "next",
                name: qsTr("Skip: %1 s back, %2 s on").arg(skips[0]).arg(skips[1]),
                act: () => pickSkips(menu)
            }
        ];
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
            if (podcasts.sleepAtEnd)
                podcasts.sleepAtEnd = false;
            else
                podcasts.chapter(1);
        }
    }
    Timer {
        interval: 1000
        repeat: true
        running: podcasts.sleepAt > 0
        onTriggered: {
            const left = podcasts.sleepAt - Date.now();
            podcasts.sleepLeft = Math.ceil(left / 60000);
            if (left > 0)
                return;
            podcasts.sleep(0);
            if (podcasts.player.playing)
                podcasts.player.toggle();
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
