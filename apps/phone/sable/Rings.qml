import QtQuick
import Marathon.Platform 1.0
import "People.js" as People
import "ui/Sims.js" as Sims

// What callers ring with. The shell keeps it and rings by it
// (crates/marathon-shell-native/src/ring_rules.rs).
QtObject {
    id: rings

    // As the shell last said: { rules: [{ group, numbers, slot, tone,
    // vibration }], sims, tones: [{ id, name }], vibrations }.
    property var value: read("")
    readonly property var sims: value.sims
    readonly property var tones: value.tones
    readonly property var vibrations: value.vibrations

    function read(json) {
        let v = {};
        try {
            v = JSON.parse(json || "{}") || {};
        } catch (e) {}
        const list = name => Array.isArray(v[name]) ? v[name] : [];
        return {
            rules: list("rules"),
            sims: list("sims"),
            tones: list("tones"),
            vibrations: list("vibrations")
        };
    }

    function refresh() {
        value = read(Telephony.rings());
    }

    // The rule of a group, or of the person with one of `numbers`, for a SIM.
    function rule(group, numbers, slot) {
        const keys = numbers.map(People.numberKey);
        const own = value.rules.find(r => r.group === group && r.slot === slot && (group !== "person" || r.numbers.some(n => keys.includes(People.numberKey(n))))) || {};
        // Each SIM's ringtone is kept with the SIM.
        const sim = group === "all" ? sims.find(s => s.slot === slot) : null;
        return {
            tone: (sim ? sim.tone : own.tone) || "",
            vibration: own.vibration || ""
        };
    }

    function set(group, numbers, slot, change) {
        const now = Object.assign(rule(group, numbers, slot), change);
        value = read(Telephony.setRing(group, numbers, slot, now.tone, now.vibration));
    }

    function toneName(id) {
        const tone = tones.find(t => t.id === id);
        return tone ? tone.name : "";
    }

    function vibrationName(id) {
        return ({
                long: qsTr("Long"),
                single: qsTr("Single"),
                double: qsTr("Double"),
                quick: qsTr("Quick"),
                heartbeat: qsTr("Heartbeat"),
                none: qsTr("None")
            })[id] || "";
    }

    // "Meridian, Double · Work: Tempo", "" with nothing set.
    function summary(group, numbers) {
        return [0].concat(sims.length > 1 ? sims.map(s => s.slot) : []).map(slot => {
            const own = rule(group, numbers, slot);
            const what = [toneName(own.tone), own.vibration === "" ? "" : qsTr("vibration: %1").arg(vibrationName(own.vibration))].filter(t => t !== "").join(", ");
            return what === "" || slot === 0 ? what : qsTr("%1: %2").arg(Sims.tag(sims, slot)).arg(what);
        }).filter(t => t !== "").join(" · ");
    }
}
