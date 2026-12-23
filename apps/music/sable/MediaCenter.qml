import QtQuick
import Marathon.Silica 1.0
import Nemo.Configuration 1.0
import "../Playlists.js" as Playlists
import "Media.js" as Media

// The songs, the FM tuner and the online stations as one player: what is
// playing, what the controls act on, and the lists the Media pages show.
Item {
    id: center

    // The app: its tracks, recordings, playlists and player.
    property var music
    property var radio

    // What plays, or played last: the controls act on it.
    property string source: "song" // "song" | "radio"
    readonly property var track: music.player.currentTrack
    readonly property bool onAir: source === "radio" && Media.isFm(radio.station)
    readonly property bool playing: source === "radio" ? radio.playing : music.player.playing
    readonly property bool recording: radio.recordingSince > 0

    // What is playing, in words; `kind` is "fm", "online", "song",
    // "recording" or "".
    readonly property var now: _now()

    property var fmStations: []
    property var nearby: []
    property var recents: []
    property var starredStations: []

    property var presetStore: ConfigurationValue {
        key: "/apps/music/fmPresets"
        defaultValue: "{}"
    }
    readonly property var presets: Media.parse(presetStore.value, {})

    // Favourite songs and playlists; favourite stations are the radio's.
    property var starStore: ConfigurationValue {
        key: "/apps/music/favourites"
        defaultValue: "[]"
    }
    readonly property var stars: Media.parse(starStore.value, [])

    readonly property Podcasts podcasts: Podcasts {
        player: center.music.player
        onNotice: text => center.notice(text)
    }
    readonly property SoundCenter sound: SoundCenter {}

    signal notice(string text)

    function _now() {
        if (source === "radio" && radio.station) {
            const fm = Media.isFm(radio.station);
            const station = fm ? Media.joined([Media.mhz(Media.khz(radio.station)), stationName(radio.station)]) : radio.station.name;
            return {
                kind: fm ? "fm" : "online",
                title: radio.title !== "" ? radio.title : station,
                detail: radio.connecting ? qsTr("Connecting…") : radio.broken ? qsTr("Not playing: no connection to the station") : radio.title !== "" ? Media.joined([station, radio.artist]) : fm ? qsTr("Live FM") : radio.station.country
            };
        }
        if (track) {
            const cut = Media.recording(track);
            return {
                kind: cut ? "recording" : track.podcast ? "podcast" : "song",
                title: cut ? recordingTitle(cut) : track.title,
                detail: cut ? recordingDate(cut) : track.artist
            };
        }
        return {
            kind: "",
            title: "",
            detail: ""
        };
    }

    // An FM station without an RDS name is called by its frequency, which
    // the row shows already.
    function stationName(station) {
        return /^\d+\.\d FM$/.test(station.name) ? qsTr("FM station") : station.name;
    }

    function stationDetail(station) {
        if (Media.isFm(station))
            return Media.joined([station.call, station.tags]);
        return Media.joined([station.region || station.country, station.tags]);
    }

    function recordingTitle(cut) {
        return Media.joined(["FM " + cut.mhz, cut.station]);
    }

    function recordingDate(cut) {
        const now = new Date();
        const day = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        const time = Qt.formatTime(cut.date, Qt.locale().timeFormat(Locale.ShortFormat));
        if (cut.date >= day)
            return qsTr("Today %1").arg(time);
        if (cut.date >= new Date(day.getFullYear(), day.getMonth(), day.getDate() - 1))
            return qsTr("Yesterday %1").arg(time);
        return Media.joined([Qt.formatDate(cut.date, Locale.ShortFormat), time]);
    }

    function reload() {
        radio.local(list => {
            fmStations = Media.byFrequency(list);
            nearby = list.filter(s => !Media.isFm(s));
        });
        reloadStars();
        radio.recents(list => recents = list.filter(s => !Media.isFm(s)));
    }

    function reloadStars() {
        radio.favourites(list => starredStations = list);
    }

    // FM needs the headphones' cable as its aerial, and never plays from
    // the internet instead.
    function _aerial() {
        if (radio.headset)
            return true;
        notice(qsTr("Plug in wired headphones for FM"));
        return false;
    }

    function playFm(station) {
        if (_aerial())
            radio.playFm(station, fmStations);
    }

    function tune(khz) {
        if (!_aerial())
            return;
        const to = Media.clamp(khz);
        const known = fmStations.find(s => Media.khz(s) === to);
        if (known)
            radio.playFm(known, fmStations);
        else
            radio.tune(to);
    }

    function playOnline(station, list) {
        radio.playOnline(station, list);
    }

    function playTracks(tracks, index) {
        music.player.playTracks(tracks, index);
    }

    function playPlaylist(playlist) {
        const tracks = Playlists.tracksOf(playlist, music.tracks);
        if (tracks.length > 0)
            playTracks(tracks, 0);
        else
            notice(qsTr("This playlist is empty"));
    }

    function toggle() {
        if (source === "song")
            music.player.toggle();
        else if (radio.playing)
            radio.pause();
        else if (!onAir || _aerial())
            radio.resume();
    }

    // On the FM page the controls are the tuner's, whatever else plays.
    function toggleFm() {
        if (onAir)
            toggle();
        else
            tune(radio.frequency);
    }

    function stepFm(up) {
        const to = Media.neighbour(fmStations, radio.frequency, up);
        if (to)
            playFm(to);
        else if (_aerial())
            up ? radio.next() : radio.previous();
    }

    function step(forward) {
        if (onAir)
            stepFm(forward);
        else if (source === "radio")
            forward ? radio.next() : radio.previous();
        else if (track && track.podcast)
            podcasts.skip(forward ? 30 : -15);
        else
            forward ? music.player.next() : music.player.previous();
    }

    function toggleRecording() {
        if (recording)
            radio.stopRecording();
        else if (radio.onFm)
            radio.record();
        else
            notice(qsTr("Start FM first, then record"));
    }

    function savePreset(n, khz) {
        presetStore.value = JSON.stringify(Media.withPreset(presets, n, khz));
        notice(qsTr("%1 saved as preset %2").arg(Media.mhz(khz)).arg(n));
    }

    function tunePreset(n) {
        if (presets[n])
            tune(presets[n]);
        else
            notice(qsTr("Preset %1 is empty").arg(n));
    }

    function isStarred(kind, item) {
        switch (kind) {
        case "station":
            return starredStations.some(s => s.id === item.id);
        case "song":
            return stars.some(s => s.kind === kind && s.path === item.path);
        case "playlist":
            return stars.some(s => s.kind === kind && s.id === item.id);
        }
        return false;
    }

    function star(kind, item) {
        const on = !isStarred(kind, item);
        if (kind === "station") {
            radio.setFavourite(item, on, reloadStars);
            return;
        }
        const others = stars.filter(s => s.kind !== kind || (kind === "song" ? s.path !== item.path : s.id !== item.id));
        if (on)
            others.push(kind === "song" ? {
                kind: kind,
                path: item.path
            } : {
                kind: kind,
                id: item.id
            });
        starStore.value = JSON.stringify(others);
    }

    // The favourites as rows, in the order they were starred, then stations.
    function starRows() {
        const byPath = {};
        for (const t of music.tracks)
            byPath[t.path] = t;
        const rows = [];
        for (const s of stars) {
            const item = s.kind === "song" ? byPath[s.path] : music.playlists.find(p => p.id === s.id);
            if (item)
                rows.push({
                    kind: s.kind,
                    item: item
                });
        }
        return rows.concat(starredStations.map(s => ({
                    kind: "station",
                    item: s
                })));
    }

    function isCurrent(kind, item) {
        if (kind === "station")
            return source === "radio" && radio.station !== null && radio.station.id === item.id;
        if (kind === "song" || kind === "recording")
            return source === "song" && track !== null && track.path === (kind === "song" ? item.path : item.track.path);
        return false;
    }

    Component.onCompleted: {
        if (radio.playing)
            source = "radio";
        reload();
    }

    Connections {
        target: center.radio

        function onPlayingChanged() {
            if (!center.radio.playing)
                return;
            center.source = "radio";
            if (center.music.player.playing)
                center.music.player.toggle();
        }
        function onReadyChanged() {
            center.reload();
        }
        function onScanningChanged() {
            if (!center.radio.scanning)
                center.reload();
        }
    }

    // Scanned stations are named one by one, as each one's RDS is read.
    property bool bandShown: false
    Timer {
        interval: 5000
        repeat: true
        running: center.bandShown && center.fmStations.some(s => !s.rds)
        onTriggered: center.radio.local(list => center.fmStations = Media.byFrequency(list))
    }

    readonly property string _stationId: radio.station ? radio.station.id : ""
    on_StationIdChanged: radio.recents(list => recents = list.filter(s => !Media.isFm(s)))

    Connections {
        target: center.music.player

        function onPlayingChanged() {
            if (!center.music.player.playing)
                return;
            center.source = "song";
            if (center.radio.playing)
                center.radio.pause();
        }
    }
}
