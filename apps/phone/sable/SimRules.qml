import QtQuick
import Marathon.Platform 1.0
import Nemo.Configuration 1.0
import "People.js" as People

// Which SIM a call goes by when there are two: one for a person, one for
// numbers that start alike, one for the favourites, else the SIM last used
// with that number if the owner wants that, else the one for calls. A SIM is
// known by its card, so a rule holds in either slot; a rule for a SIM that is
// not in the phone waits.
QtObject {
    id: rules

    property var store: ConfigurationValue {
        key: "/apps/phone/simRules"
        defaultValue: ""
    }
    readonly property var value: read(store.value)
    // [{ start or person or group, card, name }]
    readonly property var list: value.rules
    // Use the SIM last used with a number again.
    readonly property bool again: value.again
    readonly property var sims: Telephony.sims
    readonly property bool wanted: sims.length > 1

    function read(json) {
        let v = {};
        try {
            v = JSON.parse(json || "{}") || {};
        } catch (e) {}
        return {
            rules: Array.isArray(v.rules) ? v.rules.filter(r => r && r.card) : [],
            again: v.again === true
        };
    }

    function _save(change) {
        store.value = JSON.stringify(Object.assign(read(store.value), change));
    }

    function setAgain(on) {
        _save({
            again: on
        });
    }

    // Digits as they are dialled: "+44 20" is "+4420", and 00 is +.
    function digits(text) {
        return String(text).replace(/[^\d+*#]/g, "").replace(/^00/, "+");
    }

    function _same(a, b) {
        return (a.start || "") === (b.start || "") && (a.person || "") === (b.person || "") && (a.group || "") === (b.group || "");
    }

    function _slot(rule) {
        const sim = rule ? sims.find(s => s.card === rule.card) : null;
        return sim ? sim.slot : 0;
    }

    // `what` is { start } or { person } or { group }; slot 0 forgets it.
    function set(what, slot, name) {
        const sim = sims.find(s => s.slot === slot);
        const rest = list.filter(r => !_same(r, what));
        _save({
            rules: sim && sim.card ? rest.concat([Object.assign({
                    card: sim.card,
                    name: name || ""
                }, what)]) : rest
        });
    }

    // The slot a rule gives `what`, 0 without one.
    function slotOf(what) {
        return _slot(list.find(r => _same(r, what)));
    }

    // The slot to call `number` with, 0 to be asked.
    function pick(number, contact, history) {
        const usual = Telephony.callsSim;
        if (!wanted)
            return usual;
        const key = People.numberKey(number);
        const own = key === "" ? 0 : slotOf({
            person: key
        });
        if (own)
            return own;
        const dialled = digits(number);
        // The longest start says most.
        const starts = list.filter(r => r.start && dialled.startsWith(r.start) && _slot(r)).sort((a, b) => b.start.length - a.start.length);
        if (starts.length > 0)
            return _slot(starts[0]);
        const favourite = contact && contact.favorite ? slotOf({
            group: "favourites"
        }) : 0;
        if (favourite)
            return favourite;
        if (again && key !== "") {
            const last = history.find(c => c.sim > 0 && People.numberKey(c.number) === key && sims.some(s => s.slot === c.sim));
            if (last)
                return last.sim;
        }
        return usual;
    }
}
