import QtQuick
import Sailfish.Silica 1.0
import Marathon.Platform 1.0

// The small screen some phones have on the back
// (shell/qml/components/BackScreenKeeper.qml).
RowsPage {
    id: page

    readonly property var backNotifications: [
        {
            id: "all",
            title: qsTr("With their text")
        },
        {
            id: "title",
            title: qsTr("Who or what from")
        },
        {
            id: "none",
            title: qsTr("Not shown")
        }
    ]
    readonly property var backFaces: [
        {
            id: "plain",
            title: qsTr("Plain")
        },
        {
            id: "stacked",
            title: qsTr("Large")
        },
        {
            id: "hands",
            title: qsTr("Hands")
        }
    ]
    // Set here; Settings.get tells of no change.
    property var backSet: ({})

    // Text in the settings' file, as the shell reads them.
    function back(key, otherwise) {
        return key in backSet ? backSet[key] : String(Settings.get("backScreen/" + key, otherwise));
    }
    function setBack(key, value) {
        backSet = Object.assign({}, backSet, {
            [key]: String(value)
        });
        Settings.set("backScreen/" + key, String(value));
    }

    function backRows() {
        const on = back("on", "true") === "true";
        const touch = back("touch", "false") === "true";
        const level = Number(back("brightness", "50"));
        const all = [
            {
                id: "backOn",
                icon: "phone",
                title: qsTr("Use the back screen"),
                detail: qsTr("The time, notifications, calls, alarms and music"),
                on: on,
                act: () => page.setBack("on", !on)
            }
        ];
        return !on ? all : all.concat([pickRow({
                id: "backFace",
                icon: "clock",
                title: qsTr("Clock")
            }, backFaces, back("face", "plain"), id => page.setBack("face", id)),
            {
                id: "backWeather",
                icon: "cloud-sun",
                title: qsTr("Weather"),
                on: back("weather", "true") === "true",
                act: on => page.setBack("weather", on)
            },
            {
                id: "backLeaving",
                icon: "power",
                title: qsTr("When the main screen goes off"),
                on: back("leaving", "true") === "true",
                act: on => page.setBack("leaving", on)
            },
            {
                id: "backAlong",
                icon: "phone",
                title: qsTr("When the main screen goes on"),
                on: back("along", "false") === "true",
                act: on => page.setBack("along", on)
            },
            {
                id: "backTouch",
                icon: "gestures",
                title: qsTr("Touch"),
                detail: qsTr("Experimental. Lights it, and its buttons work, while the main screen is off or a call rings"),
                on: touch,
                act: on => page.setBack("touch", on)
            },
            {
                id: "backCharging",
                icon: "battery",
                title: qsTr("Always while charging"),
                on: back("charging", "false") === "true",
                act: on => page.setBack("charging", on)
            },
            pickRow({
                id: "backNotifications",
                icon: "bell",
                title: qsTr("Notifications")
            }, backNotifications, back("notifications", "title"), id => page.setBack("notifications", id)), back("notifications", "title") === "none" ? null : {
                id: "backApps",
                icon: "apps",
                title: qsTr("Apps"),
                detail: qsTr("Whose notifications show there"),
                act: () => pageStack.push(Qt.resolvedUrl("BackScreenAppsPage.qml"))
            },
            {
                id: "backCalls",
                icon: "incoming",
                title: qsTr("Incoming calls"),
                on: back("calls", "true") === "true",
                act: on => page.setBack("calls", on)
            },
            touch && back("calls", "true") === "true" ? {
                id: "backAnswers",
                icon: "call",
                title: qsTr("Answer and decline there"),
                detail: qsTr("Hold a button for a moment"),
                on: back("answers", "true") === "true",
                act: on => page.setBack("answers", on)
            } : null,
            {
                id: "backAlarms",
                icon: "alarm",
                title: qsTr("Alarms"),
                on: back("alarms", "true") === "true",
                act: on => page.setBack("alarms", on)
            },
            {
                id: "backMusic",
                icon: "music",
                title: qsTr("Music"),
                on: back("music", "true") === "true",
                act: on => page.setBack("music", on)
            },
            pickRow({
                id: "backSeconds",
                icon: "timer",
                title: qsTr("Stays lit")
            }, [5, 10, 30, 60].map(n => ({
                        id: n,
                        title: qsTr("%n seconds", "", n)
                    })), Number(back("seconds", "10")), n => page.setBack("seconds", n)),
            {
                id: "backBrightness",
                icon: "sun",
                title: qsTr("Brightness"),
                from: 5,
                level: level,
                late: true,
                value: qsTr("%1%").arg(level),
                set: level => page.setBack("brightness", level)
            }
        ]).filter(r => r);
    }

    objectName: "backScreenPage"
    title: qsTr("Back screen")
    rows: backRows()
}
