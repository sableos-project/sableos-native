pragma Singleton
import QtQml

QtObject {
    property bool modemAvailable: true
    property bool modemEnabled: false
    property bool simPresent: true
    property string callState: "idle"
    property var activeBroadcasts: []
    property string operatorName: ""
    property string calls: "[]"
    property var callLog: []
    function answerWaiting(endCurrent) {
        callLog = callLog.concat([endCurrent ? "end" : "hold"]);
    }
    function declineWaiting() {
        callLog = callLog.concat(["decline"]);
    }
    property var sims: []
    property int callSim: 0
    property int dataSim: 1
    property int callsSim: 1
    function setSimFor(kind, slot) {
        callLog = callLog.concat([kind + " " + slot]);
    }
    function setSimLabel(slot, name, color) {
        callLog = callLog.concat(["label " + slot + " " + name + " " + color]);
    }
    property bool speakerphone: false
    property bool callMuted: false
    function setSpeakerphone(on) {
        speakerphone = on;
    }
    function setCallMuted(muted) {
        callMuted = muted;
    }
    signal broadcastReceived(var broadcast)
    function answer() {
        callState = "active";
    }
    function hangup() {
        callState = "idle";
    }
    function acknowledge(path) {
        activeBroadcasts = activeBroadcasts.filter(b => b.path !== path);
    }

    function textTone(slot) {
        return "";
    }
    function setCallRules(json) {
    }
    function ringTone(number) {
        return "";
    }
    function ringVibration(number) {
        return [1000, 500];
    }
    function isQuietCaller(number) {
        return false;
    }
    function isBlockedSender(number) {
        return false;
    }
}
