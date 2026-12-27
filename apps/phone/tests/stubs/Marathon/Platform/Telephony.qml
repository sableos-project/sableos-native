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
