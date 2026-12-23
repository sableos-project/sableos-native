import QtQuick
import Nemo.Configuration 1.0
import "People.js" as People

// Who may ring: the numbers and ranges the owner blocked, and what happens
// to callers who hide their number or are in no contact. The shell keeps to
// it (crates/marathon-shell-native/src/call_rules.rs) and reads it here.
QtObject {
    id: rules

    property var store: ConfigurationValue {
        key: "/apps/phone/callRules"
        defaultValue: ""
    }
    readonly property var value: read(store.value)
    readonly property var numbers: value.numbers
    readonly property var starts: value.starts
    // "ring", "quiet" or "block".
    readonly property string hidden: value.hidden
    readonly property string unknown: value.unknown

    function read(json) {
        let v = {};
        try {
            v = JSON.parse(json || "{}") || {};
        } catch (e) {}
        const how = h => ["quiet", "block"].indexOf(h) >= 0 ? h : "ring";
        return {
            numbers: Array.isArray(v.numbers) ? v.numbers.map(String) : [],
            starts: Array.isArray(v.starts) ? v.starts.map(String) : [],
            hidden: how(v.hidden),
            unknown: how(v.unknown)
        };
    }

    function _save(change) {
        store.value = JSON.stringify(Object.assign(read(store.value), change));
    }

    function isBlocked(number) {
        const key = People.numberKey(number);
        return key !== "" && numbers.some(n => People.numberKey(n) === key);
    }

    function block(number) {
        if (People.numberKey(number) !== "" && !isBlocked(number))
            _save({
                numbers: numbers.concat([String(number).trim()])
            });
    }

    function unblock(number) {
        const key = People.numberKey(number);
        _save({
            numbers: numbers.filter(n => People.numberKey(n) !== key)
        });
    }

    // Every number that starts with `start`.
    function blockRange(start) {
        const s = String(start).trim();
        if (/\d/.test(s) && starts.indexOf(s) < 0)
            _save({
                starts: starts.concat([s])
            });
    }

    function unblockRange(start) {
        _save({
            starts: starts.filter(s => s !== start)
        });
    }

    function setHidden(how) {
        _save({
            hidden: how
        });
    }

    function setUnknown(how) {
        _save({
            unknown: how
        });
    }
}
