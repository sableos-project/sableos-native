import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0

// The sounds there are; a press chooses one and plays it.
RowsPage {
    id: page

    // "ringtone", "notification", "alarm" or "timer".
    property string soundType: "ringtone"
    // A sound for one SIM: its slot and the sound it has, "" for the phone's.
    property int simSlot: 0
    property string simTone
    readonly property string key: ({
            ringtone: "ringtone",
            notification: "notificationSound",
            alarm: "alarmSound",
            timer: "timerSound"
        })[soundType]
    readonly property string current: simSlot > 0 ? simTone : Settings[key]
    readonly property var sounds: ({
            ringtone: Settings.availableRingtones,
            notification: Settings.availableNotificationSounds,
            alarm: Settings.availableAlarmSounds,
            timer: Settings.availableTimerSounds
        })[soundType]()

    function choose(path) {
        if (simSlot > 0) {
            simTone = path;
            if (soundType === "notification")
                Modem.setSimTextTone(simSlot, path);
            else
                Modem.setSimRingtone(simSlot, path);
        } else {
            Settings[key] = path;
        }
        if (path !== "")
            Audio.previewSound(path);
    }

    objectName: "tonesPage"
    title: ({
            ringtone: qsTr("Ringtone"),
            notification: qsTr("Notification sound"),
            alarm: qsTr("Alarm sound"),
            timer: qsTr("Timer sound")
        })[soundType]
    emptyTitle: qsTr("No sounds installed")
    rows: (simSlot > 0 ? [""] : []).concat([...sounds]).map(path => ({
                id: path || "phone",
                icon: path === page.current ? "check" : "music",
                lit: path === page.current,
                title: path === "" ? page.soundType === "notification" ? qsTr("The phone's sound") : qsTr("The phone's ringtone") : Settings.formatSoundName(path),
                leaf: true,
                act: () => page.choose(path)
            }))
    // Opens on the one in use.
    Component.onCompleted: focusRow = current || "phone"
}
