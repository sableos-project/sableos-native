import QtQuick

// Standalone configurable Fn tap/hold. Any physical chord disarms the tap
// without changing how the compositor delivers the other key.
QtObject {
    id: key

    property bool available: true
    property string pressAction: "home"
    property string holdAction: "none"
    property int holdInterval: 500
    readonly property bool down: _down
    property bool _down: false
    property bool _consumed: false
    property string _pressAction: "none"
    property string _holdAction: "none"

    signal actionRequested(string action)

    onAvailableChanged: if (!available)
        cancel()

    property Timer holdTimer: Timer {
        interval: key.holdInterval
        repeat: false
        onTriggered: {
            if (!key.down || key._consumed || !key.available)
                return;
            key._consumed = true;
            key.actionRequested(key._holdAction);
        }
    }

    function press() {
        if (!available || down)
            return;
        _pressAction = pressAction;
        _holdAction = holdAction;
        _down = true;
        _consumed = false;
        if (_holdAction !== "none")
            holdTimer.restart();
    }

    function useChord() {
        if (!down)
            return;
        _consumed = true;
        holdTimer.stop();
    }

    function release() {
        if (!down)
            return;
        const action = available && !_consumed ? _pressAction : "none";
        cancel();
        if (action !== "none")
            actionRequested(action);
    }

    function cancel() {
        holdTimer.stop();
        _down = false;
        _consumed = false;
        _pressAction = "none";
        _holdAction = "none";
    }
}
