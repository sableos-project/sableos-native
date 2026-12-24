import QtQuick
import "Sound.js" as Sound
import "ui"

// The outputs and the equalizer (org.sableos.Sound).
Item {
    id: sound

    property var outputs: [] // [{ id, name, kind, used }]
    property bool on: false
    property string preset: "flat"
    property var gains: Sound.presets[0].gains
    property bool bestLdac: false
    property string fault
    readonly property var output: outputs.find(o => o.used) || null
    readonly property string kind: output ? output.kind : "speaker"

    property var service: Service {
        name: "Sound"
    }

    function look() {
        service.ask("Outputs", "", [], json => {
            // Not each time anew: a row would lose the focus.
            if (json !== JSON.stringify(outputs))
                outputs = JSON.parse(json);
        });
    }

    function reload() {
        look();
        service.ask("Equalizer", "", [], json => {
            const now = JSON.parse(json);
            on = now.on;
            gains = now.gains;
            preset = Sound.named(gains);
        });
        service.ask("BestLdac", "", [], best => bestLdac = best === true);
    }

    function setBestLdac(to) {
        bestLdac = to;
        service.ask("SetBestLdac", "b", [to], () => later.restart(), () => bestLdac = !to);
    }

    function use(id) {
        service.ask("UseOutput", "s", [id], () => later.restart(), () => fault = qsTr("Sound could not be moved there."));
    }

    function turn(to) {
        on = to;
        _send.restart();
    }

    function choose(id) {
        gains = Sound.preset(id).gains;
        preset = id;
        on = true;
        _send.restart();
    }

    function setBand(band, gain) {
        gains = Sound.set(gains, band, gain);
        preset = Sound.named(gains);
        on = true;
        _send.restart();
    }

    function presetName(id) {
        switch (id) {
        case "flat":
            return qsTr("Flat");
        case "bass":
            return qsTr("More bass");
        case "treble":
            return qsTr("More treble");
        case "rock":
            return qsTr("Rock");
        case "jazz":
            return qsTr("Jazz");
        case "classical":
            return qsTr("Classical");
        case "voice":
            return qsTr("Voice");
        case "quiet":
            return qsTr("Quiet listening");
        }
        return qsTr("Your own");
    }

    // The sound stops for a moment each time, so not at every step.
    readonly property Timer _send: Timer {
        interval: 500
        onTriggered: sound.service.ask("SetEqualizer", ["b", "s", "ad"], [sound.on, sound.preset, sound.gains], () => sound.fault = "", () => sound.fault = qsTr("The equalizer could not be changed."))
    }
    Timer {
        id: later

        interval: 300
        onTriggered: sound.look()
    }

    Component.onCompleted: reload()
}
