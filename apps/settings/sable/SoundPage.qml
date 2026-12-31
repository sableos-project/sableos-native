import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../SettingsLogic.js" as Logic

// How loud the phone is, what it plays, and when.
RowsPage {
    id: page

    readonly property var profiles: [
        {
            id: "normal",
            name: qsTr("Normal")
        },
        {
            id: "loud",
            name: qsTr("Loud")
        },
        {
            id: "vibrate",
            name: qsTr("Vibrate only")
        },
        {
            id: "calls",
            name: qsTr("Phone calls only")
        },
        {
            id: "silent",
            name: qsTr("All alerts off")
        },
        {
            id: "bedside",
            name: qsTr("Bedside")
        }
    ]
    readonly property bool sounds: ["normal", "loud", "calls"].indexOf(Settings.audioProfile) >= 0
    // Counts the apps' streams as they come and go.
    property int revision: 0

    function percentText(level) {
        return qsTr("%1%").arg(level);
    }

    function toneRow(type, icon, title) {
        const key = type === "ringtone" ? type : type + "Sound";
        return {
            id: type,
            section: qsTr("Tones"),
            icon: icon,
            title: title,
            detail: Settings.formatSoundName(Settings[key]),
            act: () => pageStack.push(Qt.resolvedUrl("TonesPage.qml"), {
                    soundType: type
                })
        };
    }

    // Ringtones, notifications and alarms have their own levels, which the
    // media volume does not scale.
    function volumeRow(key, title) {
        const level = Logic.percent(Settings[key]);
        return {
            id: key,
            section: qsTr("Tones"),
            icon: "speaker",
            title: title,
            level: level,
            late: true,
            value: percentText(level),
            set: level => Settings[key] = level / 100
        };
    }

    function streamRow(stream) {
        const level = Logic.percent(stream.volume);
        const id = stream.streamId;
        const muted = stream.muted;
        return {
            id: "stream-" + id,
            section: qsTr("App volume"),
            icon: muted ? "mute" : "speaker",
            title: stream.appName,
            level: level,
            value: muted ? qsTr("Muted") : percentText(level),
            set: level => Audio.setStreamVolume(id, level / 100),
            menu: [
                {
                    icon: muted ? "speaker" : "mute",
                    name: muted ? qsTr("Unmute") : qsTr("Mute"),
                    act: () => Audio.setStreamMuted(id, !muted)
                }
            ]
        };
    }

    function streamRows() {
        revision;
        const out = [];
        for (let i = 0; i < streams.count; i++) {
            const item = streams.itemAt(i);
            if (item)
                out.push(streamRow(item.model));
        }
        return out;
    }

    objectName: "soundPage"
    title: qsTr("Sound and alerts")
    rows: [
        {
            id: "profile",
            icon: "bell",
            title: qsTr("Sound profile"),
            detail: sounds ? qsTr("Each has its own tones and volumes") : qsTr("This one makes no sound"),
            value: (profiles.find(p => p.id === Settings.audioProfile) || profiles[0]).name,
            choices: profiles.map(p => ({
                        name: p.name,
                        on: p.id === Settings.audioProfile,
                        act: () => Settings.audioProfile = p.id
                    }))
        },
        {
            id: "media",
            icon: Audio.muted ? "mute" : "music",
            title: qsTr("Music and video"),
            level: Logic.percent(Audio.volume),
            value: Audio.muted ? qsTr("Muted") : percentText(Logic.percent(Audio.volume)),
            set: level => Audio.setVolume(level / 100)
        },
        {
            id: "mute",
            icon: "mute",
            title: qsTr("Mute music and video"),
            detail: qsTr("Tones and alarms keep their own volume"),
            on: Audio.muted,
            act: () => Audio.setMuted(!Audio.muted)
        },
        Modem.available ? toneRow("ringtone", "call", qsTr("Ringtone")) : null, Modem.available ? volumeRow("ringtoneVolume", qsTr("Ringtone volume")) : null, toneRow("notification", "bell", qsTr("Notification sound")), volumeRow("notificationVolume", qsTr("Notification volume")), toneRow("alarm", "alarm", qsTr("Alarm sound")), toneRow("timer", "timer", qsTr("Timer sound")), volumeRow("alarmVolume", qsTr("Alarm volume")), Haptics.available ? {
            id: "vibration",
            section: qsTr("Vibration"),
            icon: "vibrate",
            title: qsTr("Vibration"),
            detail: qsTr("Off stops all of it, key presses too"),
            on: Settings.vibrationEnabled,
            act: () => Settings.vibrationEnabled = !Settings.vibrationEnabled
        } : null, ...streamRows()].filter(r => r)

    Repeater {
        id: streams

        model: Audio.perAppVolumeSupported ? Audio.streams : null
        onItemAdded: page.revision++
        onItemRemoved: page.revision++

        Item {
            required property var model
        }
    }
}
