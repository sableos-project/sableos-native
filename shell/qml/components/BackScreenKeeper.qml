import MarathonOS.Shell 1.0
import QtQuick

// When the screen on the phone's back is lit and what it tells
// (BackScreenFace.qml draws it): who calls; a notification while the phone is
// locked; the time as the main screen goes off, on a key, or all the while on
// the charger. Settings > Display has the choices.
Item {
    id: keeper

    property bool ringing: false
    property string caller: ""
    // The SIM a call comes in on, where that needs saying.
    property string line: ""

    property var choices: read()
    property var note: null
    // For its time, by something that happened or a key. The timer's own
    // `running` drops for a moment as it starts over.
    property bool asked: false
    property bool failureLatched: false
    readonly property bool called: BackScreen.available && choices.on && ringing
    readonly property bool resting: BackScreen.available && choices.on && choices.charging && Power.isPluggedIn && !Display.screenOn
    readonly property bool lit: BackScreen.available && choices.on && !failureLatched && (called || resting || asked)
    // Rear taps cannot act while the main display is on (including editing).
    readonly property bool touchAdmitted: lit && choices.touch && !Display.screenOn

    // Bound each string before sending an atomic, private pipe frame.
    function clip(value, limit) {
        return String(value || "").slice(0, limit);
    }

    readonly property string content: JSON.stringify({
        touchEnabled: touchAdmitted,
        time: clip(SystemStatusStore.timeString, 32),
        date: clip(SystemStatusStore.dateString, 64),
        battery: SystemStatusStore.batteryLevel,
        percent: SystemStatusStore.batteryLevel < 0 ? "" : qsTr("%1%").arg(SystemStatusStore.batteryLevel),
        charging: SystemStatusStore.isPluggedIn,
        call: called ? {
            name: clip(caller, 120),
            line: line !== "" ? qsTr("Incoming call · %1").arg(clip(line, 32)) : qsTr("Incoming call"),
            hint: touchAdmitted ? qsTr("Tap to silence") : ""
        } : null,
        note: called || !note ? null : {
            app: clip(note.app, 60),
            title: clip(note.title, 120),
            body: clip(note.body, 240),
            more: note.more
        },
        media: !called && !note && MPRIS2Controller.hasActivePlayer && MPRIS2Controller.trackTitle !== "" ? {
            title: clip(MPRIS2Controller.trackTitle, 120),
            artist: clip(MPRIS2Controller.trackArtist, 120),
            playing: MPRIS2Controller.isPlaying
        } : null
    })

    signal silenceAsked

    function read() {
        const get = (key, otherwise) => String(SettingsManagerCpp.get("backScreen/" + key, otherwise));
        return {
            on: get("on", "true") === "true",
            touch: get("touch", "false") === "true",
            // With the main screen going off.
            leaving: get("leaving", "true") === "true",
            charging: get("charging", "false") === "true",
            seconds: Number(get("seconds", "10")) || 10,
            brightness: Number(get("brightness", "50")) || 50,
            // "all", "title" or "none"
            notifications: get("notifications", "title")
        };
    }

    function light() {
        choices = read();
        if (!BackScreen.available || !choices.on || failureLatched)
            return false;
        timer.interval = choices.seconds * 1000;
        timer.restart();
        asked = true;
        return true;
    }

    function dark() {
        timer.stop();
        asked = false;
        note = null;
    }

    // A key's: lights it, and turns it off again.
    function toggle() {
        if (asked)
            dark();
        else
            light();
    }

    onLitChanged: {
        if (lit) {
            BackScreen.setBrightness(Math.round(choices.brightness * 2.55));
            Power.acquireWakelock("back-screen");
            BackScreen.show(content);
        } else {
            note = null;
            BackScreen.hide();
            Power.releaseWakelock("back-screen");
        }
    }
    onContentChanged: {
        if (lit)
            BackScreen.show(content);
    }
    onRingingChanged: choices = read()
    Component.onCompleted: {
        // For Settings, which offers the choices where there is one.
        if (BackScreen.available !== (String(SettingsManagerCpp.get("backScreen/there", "false")) === "true"))
            SettingsManagerCpp.set("backScreen/there", String(BackScreen.available));
    }

    Timer {
        id: timer

        onTriggered: keeper.asked = false
    }

    Connections {
        function onNotificationReceived(notification) {
            if (!notification.alerts || !SessionStore.isLocked || NotificationService.isDndEnabled || !SettingsManagerCpp.showNotificationsOnLockScreen)
                return;
            const how = keeper.read().notifications;
            if (how === "none" || !keeper.light())
                return;
            const app = AppModel.findById(notification.appId);
            keeper.note = {
                app: app && app.name ? app.name : notification.appId,
                title: notification.title,
                body: how === "all" ? notification.body : "",
                more: keeper.note ? keeper.note.more + 1 : 0
            };
        }

        target: NotificationService
    }
    Connections {
        function onScreenOnChanged() {
            if (Display.screenOn)
                return;
            keeper.choices = keeper.read();
            if (keeper.choices.leaving && !Power.hasActiveCalls)
                keeper.light();
        }

        target: Display
    }
    Connections {
        // It is in use from the front.
        function onIsLockedChanged() {
            if (!SessionStore.isLocked)
                keeper.dark();
        }

        target: SessionStore
    }
    Connections {
        function onFailed() {
            keeper.failureLatched = true;
            keeper.dark();
        }

        function onTouched(what) {
            if (!keeper.touchAdmitted)
                return;
            if (keeper.called) {
                keeper.silenceAsked();
                return;
            }
            if (what === "previous")
                MPRIS2Controller.previous();
            else if (what === "next")
                MPRIS2Controller.next();
            else if (what === "playpause")
                MPRIS2Controller.playPause();
            else
                // A tap puts a notification away, and keeps the rest lit.
                keeper.note = null;
            keeper.light();
        }

        target: BackScreen
    }
}
