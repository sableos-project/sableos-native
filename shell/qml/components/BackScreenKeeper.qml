import MarathonOS.Shell 1.0
import QtQuick
import "../core/Weather.js" as Weather

// When the screen on the phone's back is lit and what it tells
// (BackScreenFace.qml draws it): who calls; the alarm that rings;
// a notification; the time as the main screen goes off, on a key, on a touch, or all the
// while on the charger. Settings > Back screen has the choices.
Item {
    id: keeper

    property bool ringing: false
    readonly property bool alarming: AlarmManagerCpp.activeAlarms.length > 0
    property string caller: ""
    // The SIM a call comes in on, where that needs saying.
    property string line: ""

    property var choices: read()
    // Until the phone is unlocked, or a tap puts it away.
    property var note: null
    // For its time, by something that happened or a key. The timer's own
    // `running` drops for a moment as it starts over.
    property bool asked: false
    property bool failureLatched: false
    readonly property bool called: BackScreen.available && choices.on && choices.calls && ringing
    readonly property var alarm: BackScreen.available && choices.on && choices.alarms && !ringing && AlarmManagerCpp.activeAlarms[0] || null
    readonly property bool resting: BackScreen.available && choices.on && choices.charging && Power.isPluggedIn && !Display.screenOn
    readonly property bool lit: BackScreen.available && choices.on && !failureLatched && (called || alarm !== null || resting || asked)
    // When the main screen was last lit, and whether the call that rings did it.
    property real litAt: 0
    property bool woken: false
    // Rear taps cannot act while the main screen is in use (including editing).
    // A call lights it too: that is not use.
    readonly property bool touchAdmitted: lit && choices.touch && (!Display.screenOn || called && (woken || SessionStore.isLocked))
    // Dark, a touch lights it, and only then is its touch open to the shell.
    readonly property bool awaiting: BackScreen.available && choices.on && !failureLatched && choices.touch && !lit && !Display.screenOn

    readonly property var outside: choices.weather ? WeatherClient.forecast.current || null : null
    // Read again as the time turns.
    readonly property var at: {
        const now = SystemStatusStore.timeString ? new Date() : new Date();
        return [now.getHours(), now.getMinutes()];
    }

    // Bound each string before sending an atomic, private pipe frame.
    function clip(value, limit) {
        return String(value || "").slice(0, limit);
    }

    readonly property string content: JSON.stringify({
        touchEnabled: touchAdmitted,
        face: clip(choices.face, 16),
        at: at,
        weather: outside ? clip(qsTr("%1, %2").arg(Weather.temperature(outside.temperature, SettingsManagerCpp.fahrenheit)).arg(Weather.condition(outside.symbol)), 80) : "",
        time: clip(SystemStatusStore.timeString, 32),
        date: clip(SystemStatusStore.dateString, 64),
        battery: SystemStatusStore.batteryLevel,
        percent: SystemStatusStore.batteryLevel < 0 ? "" : qsTr("%1%").arg(SystemStatusStore.batteryLevel),
        charging: SystemStatusStore.isPluggedIn,
        call: called ? {
            name: clip(caller, 120),
            line: line !== "" ? qsTr("Incoming call · %1").arg(clip(line, 32)) : qsTr("Incoming call"),
            hint: !touchAdmitted ? "" : choices.answers ? qsTr("Hold a button, or tap to silence") : qsTr("Tap to silence"),
            answers: touchAdmitted && choices.answers
        } : alarm ? {
            icon: "alarm",
            name: clip(alarm.label || alarm.time, 120),
            line: qsTr("Alarm"),
            hint: !touchAdmitted ? "" : alarm.snoozeEnabled === false ? qsTr("Tap to stop") : qsTr("Tap to snooze")
        } : null,
        note: called || alarm || !note ? null : {
            app: clip(note.app, 60),
            title: clip(note.title, 120),
            body: clip(note.body, 240),
            more: note.more
        },
        media: !called && !alarm && !note && choices.music && MPRIS2Controller.hasActivePlayer && MPRIS2Controller.trackTitle !== "" ? {
            title: clip(MPRIS2Controller.trackTitle, 120),
            artist: clip(MPRIS2Controller.trackArtist, 120),
            playing: MPRIS2Controller.isPlaying
        } : null
    })

    signal silenceAsked
    signal answerAsked
    signal declineAsked

    function read() {
        const get = (key, otherwise) => String(SettingsManagerCpp.get("backScreen/" + key, otherwise));
        return {
            on: get("on", "true") === "true",
            touch: get("touch", "false") === "true",
            // With the main screen going off.
            leaving: get("leaving", "true") === "true",
            // "plain", "hands" or "stacked"
            face: get("face", "plain"),
            weather: get("weather", "true") === "true",
            charging: get("charging", "false") === "true",
            seconds: Number(get("seconds", "10")) || 10,
            // As the main screen is lit.
            along: get("along", "false") === "true",
            calls: get("calls", "true") === "true",
            answers: get("answers", "true") === "true",
            alarms: get("alarms", "true") === "true",
            music: get("music", "true") === "true",
            // Of these apps, no notification.
            without: get("without", "").split(","),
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
            // The main screen in use tells of it too.
            if (!SessionStore.isLocked)
                note = null;
            BackScreen.hide();
            Power.releaseWakelock("back-screen");
        }
    }
    onContentChanged: {
        if (lit)
            BackScreen.show(content);
    }
    onAwaitingChanged: BackScreen.awaitTouch(awaiting)
    onRingingChanged: {
        choices = read();
        // It is lit just before the call is shown.
        woken = ringing && (!Display.screenOn || Date.now() - litAt < 5000);
    }
    onAlarmingChanged: choices = read()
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
            if (!notification.alerts || NotificationService.isDndEnabled || SessionStore.isLocked && !SettingsManagerCpp.showNotificationsOnLockScreen)
                return;
            const now = keeper.read();
            const how = now.notifications;
            if (how === "none" || now.without.includes(notification.appId) || !keeper.light())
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
            keeper.choices = keeper.read();
            if (Display.screenOn) {
                keeper.litAt = Date.now();
                if (keeper.choices.along)
                    keeper.light();
                return;
            }
            if (keeper.choices.leaving && !Power.hasActiveCalls)
                keeper.light();
        }

        target: Display
    }
    Connections {
        // It is in use from the front.
        function onIsLockedChanged() {
            if (SessionStore.isLocked)
                return;
            keeper.dark();
            keeper.note = null;
        }

        target: SessionStore
    }
    Connections {
        function onFailed() {
            keeper.failureLatched = true;
            keeper.dark();
        }

        function onTouched(what) {
            if (what === "wake" && keeper.awaiting) {
                keeper.light();
                return;
            }
            if (!keeper.touchAdmitted)
                return;
            if (keeper.called) {
                if (what === "answer")
                    keeper.answerAsked();
                else if (what === "decline")
                    keeper.declineAsked();
                else
                    keeper.silenceAsked();
                return;
            }
            if (keeper.alarm) {
                if (keeper.alarm.snoozeEnabled === false)
                    AlarmManagerCpp.dismissAlarm(keeper.alarm.id);
                else
                    AlarmManagerCpp.snoozeAlarm(keeper.alarm.id);
                return;
            }
            if (what === "previous")
                MPRIS2Controller.previous();
            else if (what === "next")
                MPRIS2Controller.next();
            else if (what === "playpause")
                MPRIS2Controller.playPause();
            else if (what === "tap")
                // A tap puts a notification away, and keeps the rest lit.
                keeper.note = null;
            keeper.light();
        }

        target: BackScreen
    }
}
