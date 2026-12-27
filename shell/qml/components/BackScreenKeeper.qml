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
    readonly property bool called: BackScreen.available && choices.on && ringing
    readonly property bool resting: BackScreen.available && choices.on && choices.charging && Power.isPluggedIn && !Display.screenOn
    readonly property bool lit: called || resting || asked

    readonly property string content: JSON.stringify({
        time: SystemStatusStore.timeString,
        date: SystemStatusStore.dateString,
        battery: SystemStatusStore.batteryLevel,
        percent: SystemStatusStore.batteryLevel < 0 ? "" : qsTr("%1%").arg(SystemStatusStore.batteryLevel),
        charging: SystemStatusStore.isPluggedIn,
        call: called ? {
            name: caller,
            line: line !== "" ? qsTr("Incoming call · %1").arg(line) : qsTr("Incoming call"),
            hint: qsTr("Tap to silence")
        } : null,
        note: note,
        media: MPRIS2Controller.hasActivePlayer && MPRIS2Controller.trackTitle !== "" ? {
            title: MPRIS2Controller.trackTitle,
            artist: MPRIS2Controller.trackArtist,
            playing: MPRIS2Controller.isPlaying
        } : null
    })

    signal silenceAsked

    function read() {
        const get = (key, otherwise) => String(SettingsManagerCpp.get("backScreen/" + key, otherwise));
        return {
            on: get("on", "true") === "true",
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
        if (!BackScreen.available || !choices.on)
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
        function onTouched(what) {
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
