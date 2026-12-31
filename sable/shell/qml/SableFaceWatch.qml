import QtQuick

// When the front camera looks for the owner's face: once each time the owner
// wakes a locked phone, and again when they turn to the lock screen or its
// PIN pad. Not when a message wakes the screen, nor just after the phone was
// locked with the screen on: the owner is still there and wanted it locked.
Item {
    id: root

    property bool locked: false
    property bool screenOn: true
    // A face was learnt and may unlock now.
    property bool ready: false
    // A PIN, a finger or a face has unlocked; the session is opening.
    property bool unlocking: false
    // A call or an alarm has the screen.
    property bool busy: false
    // A message woke the screen.
    property bool wokenByNote: false
    // The PIN pad is up.
    property bool padUp: false
    // The owner has woken the screen or used it since it locked.
    property bool turned: false
    property double wokeAt: 0
    readonly property bool wanted: locked && screenOn && ready && turned && !unlocking && !busy && (!wokenByNote || padUp)

    signal look
    signal stop

    // The owner turned to the lock screen again.
    onPadUpChanged: {
        if (!padUp)
            return;
        turned = true;
        if (wanted)
            look();
    }

    onScreenOnChanged: {
        turned = screenOn;
        if (screenOn)
            wokeAt = Date.now();
    }
    // The lock that waits for the screen to be off may fall just as it wakes.
    onLockedChanged: turned = locked && screenOn && Date.now() - wokeAt < 1000
    // A lock and a blank come one after the other: only where they end counts.
    onWantedChanged: Qt.callLater(settle)

    function settle() {
        if (wanted)
            look();
        else
            stop();
    }
}
