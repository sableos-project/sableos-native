pragma Singleton
import QtQml

QtObject {
    property string callState: "idle"
    property string activeNumber: ""
    property bool hasModem: true
    property string calls: "[]"
    property var log: []
    property var sims: []
    property int callsSim: 1
    property int callSim: 0

    signal incomingCall(string number)
    signal callActionFailed
    signal callFailed(string reason)
    signal ussdReply(string text, bool waiting)
    signal ussdFailed(string reason)
    property var cards: []
    property var ringRules: []

    function rings() {
        return JSON.stringify({
            rules: ringRules,
            sims: sims.map(s => Object.assign({
                    name: "",
                    tone: ""
                }, s)),
            tones: ["Meridian", "Tempo"].map(n => ({
                        id: "file:///" + n,
                        name: n
                    })),
            vibrations: ["long", "single", "double", "none"]
        });
    }
    function setRing(group, numbers, slot, tone, vibration) {
        ringRules = ringRules.filter(r => r.group !== group || r.slot !== slot || (group === "person" && r.numbers[0] !== numbers[0])).concat(tone + vibration === "" ? [] : [
            {
                group: group,
                numbers: numbers,
                slot: slot,
                tone: tone,
                vibration: vibration
            }
        ]);
        return rings();
    }
    function previewRing(tone, vibration) {
        record("preview:" + tone + ":" + vibration);
    }

    function reset() {
        callState = "idle";
        activeNumber = "";
        hasModem = true;
        calls = "[]";
        log = [];
        sims = [];
        callsSim = 1;
        callSim = 0;
        cards = [];
        ringRules = [];
    }
    function record(entry) {
        log = log.concat([entry]);
    }
    function setState(s) {
        callState = s;
    }
    function dial(number) {
        record("dial:" + number);
        activeNumber = number;
    }
    function dialFrom(number, slot) {
        record("dial" + slot + ":" + number);
        activeNumber = number;
    }
    function chooseSim(slot) {
        callsSim = slot;
    }
    function dialEmergency(number) {
        record("emergency:" + number);
        activeNumber = number;
    }
    function loadCards() {
        record("cards");
    }
    function sendUssd(code, slot) {
        record("ussd" + (slot || "") + ":" + code);
    }
    function respondUssd(text) {
        record("ussd-respond:" + text);
    }
    function cancelUssd() {
        record("ussd-cancel");
    }
    function answer() {
        record("answer");
    }
    function holdCall() {
        record("hold");
    }
    function mergeCalls() {
        record("merge");
    }
    function hangup() {
        record("hangup");
    }
    function sendDTMF(digit) {
        record("dtmf:" + digit);
    }
    function setCallMuted(muted) {
        record("mute:" + muted);
    }
    function setSpeakerphone(on) {
        record("speaker:" + on);
    }
}
