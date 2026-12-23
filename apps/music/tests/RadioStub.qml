import QtQuick

// marathon-radiod for the tests: `calls` is what it was asked, and the
// state changes as the daemon's would.
QtObject {
    id: radio

    property var calls: []
    property bool loaded: true
    property bool ready: true
    property var station: null
    property bool playing: false
    property bool connecting: false
    property bool broken: false
    property string title: ""
    property string artist: ""
    property bool onFm: false
    property bool headset: true
    property bool tuner: true
    property bool scanning: false
    property int frequency: 106900
    property real recordingSince: 0
    property var starred: []

    function fm(khz, name, call, tags) {
        return {
            id: "fm:" + khz,
            name: name,
            call: call || "",
            tags: tags || "",
            rds: name,
            country: "",
            region: "",
            favicon: ""
        };
    }
    function online(id, name, region, tags) {
        return {
            id: id,
            name: name,
            call: "",
            tags: tags || "",
            rds: "",
            country: "United States",
            region: region || "",
            favicon: ""
        };
    }

    property var band: [fm(104500, "KY New York", "WKYN", "Regional"), fm(105300, "La Lupe", "WLUP", "Variety"), fm(106100, "Hits", "WHIT", "Hit music"), fm(106900, "Classic", "WCLS", "Classic music"), fm(107700, "Imagen Radio", "WIMG", "News and talk")]
    property var directory: [online("a", "KEXP Seattle", "Washington", "indie · eclectic"), online("b", "WNYC", "New York", "news · talk"), online("c", "Jazz24", "Washington", "jazz")]

    function _note(what) {
        calls = calls.concat([what]);
    }
    function refresh() {
    }
    function local(done) {
        done(directory.slice(1).concat(band.slice().reverse()));
    }
    function favourites(done) {
        done(starred);
    }
    function recents(done) {
        done([band[0], directory[0]]);
    }
    function search(text, done) {
        _note("search " + text);
        done(directory.concat(band).filter(s => s.name.toLowerCase().includes(text.toLowerCase())));
    }
    function playFm(s) {
        _note("fm " + s.id);
        station = s;
        frequency = Number(s.id.substring(3));
        onFm = true;
        playing = true;
    }
    function playOnline(s) {
        _note("online " + s.id);
        station = s;
        onFm = false;
        playing = true;
    }
    function tune(khz) {
        _note("tune " + khz);
        playFm(fm(khz, (khz / 1000).toFixed(1) + " FM"));
    }
    function pause() {
        _note("pause");
        playing = false;
        onFm = false;
        recordingSince = 0;
    }
    function resume() {
        _note("resume");
        onFm = String(station.id).startsWith("fm:");
        playing = true;
    }
    function next() {
        _note("next");
    }
    function previous() {
        _note("previous");
    }
    function scan() {
        _note("scan");
    }
    function record() {
        _note("record");
        recordingSince = Date.now();
    }
    function stopRecording() {
        _note("stopRecording");
        recordingSince = 0;
    }
    function deleteRecording(file) {
        _note("delete " + file);
    }
    function setFavourite(s, on, done) {
        starred = starred.filter(x => x.id !== s.id).concat(on ? [s] : []);
        done();
    }
}
