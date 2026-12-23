import QtQuick
import Nemo.DBus 2.0

// marathon-radiod (org.marathonos.Radio1): the FM tuner and online stations.
// Its state as properties, kept current from StateChanged, and its calls.
Item {
    id: radio

    property var info: ({})
    readonly property bool loaded: info.status !== undefined
    readonly property bool ready: info.catalogue === "ready"
    readonly property var station: info.station || null
    readonly property bool playing: info.playing === true
    readonly property bool connecting: info.status === "connecting"
    readonly property bool broken: info.status === "failed"
    readonly property string title: info.title || ""
    readonly property string artist: info.artist || ""
    readonly property bool onFm: info.onFm === true
    readonly property bool headset: info.headset === true
    readonly property bool tuner: info.available === true
    readonly property bool scanning: info.scanning === true
    readonly property int frequency: info.frequency || 0
    readonly property real recordingSince: info.recordingSince || 0

    function refresh() {
        bus.call("GetState", [], s => radio.info = s);
    }

    function _list(method, done) {
        bus.call(method, [], done, () => done([]));
    }
    function local(done) {
        _list("Local", done);
    }
    function favourites(done) {
        _list("Favourites", done);
    }
    function recents(done) {
        _list("Recents", done);
    }
    function search(text, done) {
        bus.typedCall("Search", [
            {
                type: "s",
                value: text
            }
        ], done, () => done([]));
    }

    function _choose(method, station, list) {
        bus.typedCall(method, [
            {
                type: "s",
                value: station.id
            },
            {
                type: "as",
                value: (list || []).map(s => s.id)
            }
        ]);
    }
    // An FM station, over the tuner and nothing else.
    function playFm(station, list) {
        _choose("Play", station, list);
    }
    // An online station, from the internet and nothing else.
    function playOnline(station, list) {
        _choose("PlayOnline", station, list);
    }

    function tune(khz) {
        bus.typedCall("Tune", [
            {
                type: "i",
                value: khz
            }
        ]);
    }
    function pause() {
        bus.call("Pause", []);
    }
    function resume() {
        bus.call("Resume", []);
    }
    function next() {
        bus.call("Next", []);
    }
    function previous() {
        bus.call("Previous", []);
    }
    function scan() {
        bus.call("Scan", []);
    }
    function record() {
        bus.call("Record", []);
    }
    function stopRecording() {
        bus.call("StopRecording", []);
    }

    function deleteRecording(file) {
        bus.typedCall("DeleteRecording", [
            {
                type: "s",
                value: file
            }
        ]);
    }

    function setFavourite(station, on, done) {
        bus.typedCall("SetFavourite", [
            {
                type: "s",
                value: station.id
            },
            {
                type: "b",
                value: on
            }
        ], done, done);
    }

    DBusInterface {
        id: bus

        function stateChanged(s) {
            radio.info = s;
        }

        service: "org.marathonos.Radio"
        path: "/org/marathonos/Radio"
        iface: "org.marathonos.Radio1"
        signalsEnabled: true
        Component.onCompleted: radio.refresh()
    }
}
