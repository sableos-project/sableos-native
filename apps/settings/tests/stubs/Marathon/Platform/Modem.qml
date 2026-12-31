pragma Singleton
import QtQml

QtObject {
    property string apn: ""
    property string customApn: ""
    property var carrierApns: []
    property int apnLoads: 0
    function loadApn() {
        apnLoads++;
    }
    property bool refuseApn: false
    signal apnApplied(bool applied)
    function setApn(apn, user, password) {
        if (!refuseApn)
            customApn = apn;
        apnApplied(!refuseApn);
    }

    property bool available: true
    property bool simPresent: true
    property bool registered: true
    property string operatorName: "Vodafone"
    property int signalStrength: 80
    property string networkType: "LTE"
    property bool roaming: false
    property bool dataEnabled: false
    property bool dataConnected: false
    property bool dataFailed: false
    property bool dataRoamingAllowed: false
    property var supportedModes: [14, 6, 2]
    property int allowedModes: 14
    property var firmwareMissing: []
    property var sims: []
    property int callsSim: 1
    property int textsSim: 1
    property int dataSim: 1
    function setSimFor(kind, slot) {
        if (kind === "calls")
            callsSim = slot;
        else if (kind === "texts")
            textsSim = slot;
        else if (kind === "failover")
            sims = sims.map(s => Object.assign({}, s, {
                    failover: slot === 1
                }));
        else {
            dataSim = slot;
            setSimOff(slot, false);
        }
    }

    property var cards: []
    property int cardLoads: 0
    function loadCards() {
        cardLoads++;
    }
    function setNumber(slot, number) {
        cards = cards.map(c => c.slot === slot ? Object.assign({}, c, {
                number: number
            }) : c);
    }
    function setSimRingtone(slot, tone) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                ringtone: tone
            }) : s);
    }
    function setSimTextTone(slot, tone) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                textTone: tone
            }) : s);
    }
    function setSimWay(slot, way, on) {
        const kind = way === "wifi" ? "wifiCalling" : "otherCalling";
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                [kind]: on
            }) : s);
    }
    function setSimHours(slot, days, from, to) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                days: days,
                from: from,
                to: to
            }) : s);
    }
    function setSimRoaming(slot, allowed) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                dataRoaming: allowed
            }) : s);
    }
    function setSimHome(slot, home) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                homeOnly: home
            }) : s);
    }
    function setSimOff(slot, off) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                off: off,
                service: off ? "off" : "mobile"
            }) : s);
        // The uses of one that is off go to the other, as in the shell.
        const on = sims.filter(s => !s.off).map(s => s.slot);
        if (on.length === 1) {
            callsSim = on[0];
            textsSim = on[0];
        }
    }
    function setSimLabel(slot, name, color) {
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                name: name,
                color: color
            }) : s);
    }
    function setSimModes(slot, mask) {
        if (sims.length === 0)
            allowedModes = mask;
        sims = sims.map(s => s.slot === slot ? Object.assign({}, s, {
                allowed: mask
            }) : s);
    }

    function reset() {
        cards = [];
        cardLoads = 0;
        apn = "";
        customApn = "";
        carrierApns = [];
        apnLoads = 0;
        refuseApn = false;
        available = true;
        simPresent = true;
        registered = true;
        operatorName = "Vodafone";
        signalStrength = 80;
        networkType = "LTE";
        roaming = false;
        dataEnabled = false;
        dataConnected = false;
        dataFailed = false;
        dataRoamingAllowed = false;
        supportedModes = [14, 6, 2];
        allowedModes = 14;
        firmwareMissing = [];
        sims = [];
        callsSim = textsSim = dataSim = 1;
    }
    function enableData() {
        dataEnabled = true;
        dataFailed = false;
    }
    function disableData() {
        dataEnabled = false;
    }
    function setDataRoamingAllowed(allowed) {
        dataRoamingAllowed = allowed;
    }
    function setAllowedModes(mask) {
        allowedModes = mask;
    }
}
