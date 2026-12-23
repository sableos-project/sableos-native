import QtQuick
import Marathon.Platform 1.0

// Saves many contacts one after another: the address book says when each is
// done, and one that stays silent ends it.
QtObject {
    id: saver

    property var _steps: [] // [{ kind: "added" | "updated" | "deleted", id, act }]
    property int done: 0
    readonly property int total: _steps.length
    property bool running: false

    signal finished(bool all)

    function run(steps) {
        _steps = steps;
        done = 0;
        running = true;
        _next();
    }

    function _next() {
        if (!running)
            return;
        if (done === total)
            return _end(true);
        _silence.restart();
        _steps[done].act();
    }

    function _end(all) {
        _silence.stop();
        running = false;
        finished(all);
    }

    function _heard(kind, id) {
        if (!running || done === total)
            return;
        const step = _steps[done];
        // A new contact's id is not known before.
        if (step.kind !== kind || (kind !== "added" && step.id !== id))
            return;
        done++;
        Qt.callLater(_next);
    }

    property Timer _silence: Timer {
        interval: 10000
        onTriggered: saver._end(false)
    }
    property Connections _book: Connections {
        target: Contacts

        function onContactAdded(id) {
            saver._heard("added", id);
        }
        function onContactUpdated(id) {
            saver._heard("updated", id);
        }
        function onContactDeleted(id) {
            saver._heard("deleted", id);
        }
    }
}
