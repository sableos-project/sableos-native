import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../SettingsLogic.js" as Logic

// The screen: how bright, how large, how warm, and when it goes off.
RowsPage {
    id: page

    readonly property var restingModes: [
        {
            id: "quality",
            title: qsTr("Quality"),
            description: qsTr("All greys, for reading and pictures")
        },
        {
            id: "text",
            title: qsTr("Text"),
            description: qsTr("Black and white, crisp and quick")
        }
    ]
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
    // Set here; Settings.get tells of no change.
    property var backSet: ({})

    // The small screen some phones have on the back
    // (shell/qml/components/BackScreenKeeper.qml). Text in the settings'
    // file, as the shell reads them.
    function back(key, otherwise) {
        return key in backSet ? backSet[key] : String(Settings.get("backScreen/" + key, otherwise));
    }
    function setBack(key, value) {
        backSet = Object.assign({}, backSet, {
            [key]: String(value)
        });
        Settings.set("backScreen/" + key, String(value));
    }

    function time(minutes) {
        return Format.formatDate(Logic.timeOfDay(minutes), Formatter.TimeValue);
    }

    function pickTime(minutes, chosen) {
        const dialog = pageStack.push(timePicker, {
            hour: Math.floor(minutes / 60),
            minute: minutes % 60
        });
        dialog.accepted.connect(() => chosen(dialog.hour * 60 + dialog.minute));
    }

    function timeRow(id, section, title, minutes, chosen) {
        return {
            id: id,
            section: section,
            icon: "clock",
            title: title,
            value: time(minutes),
            act: () => page.pickTime(minutes, chosen)
        };
    }

    // A row with one of `options` ({ id, title, description }) chosen.
    function pickRow(row, options, now, act) {
        const chosen = options.find(o => o.id === now) || options[0];
        return Object.assign({
            value: chosen.title,
            choices: options.map(o => ({
                        name: o.title,
                        detail: o.description || "",
                        on: o === chosen,
                        act: () => act(o.id)
                    }))
        }, row);
    }

    function screenRows() {
        const level = Logic.percent(Display.brightness);
        const scale = Logic.nearestIndex(Logic.scales.map(s => s.factor), Settings.userScaleFactor);
        return [
            {
                id: "brightness",
                icon: "sun",
                title: qsTr("Brightness"),
                level: level,
                value: qsTr("%1%").arg(level),
                set: level => Display.brightness = level / 100
            },
            Display.lightSensorAvailable ? {
                id: "autoBrightness",
                icon: "assistant",
                title: qsTr("Automatic brightness"),
                detail: qsTr("Follows the light, and learns from you"),
                on: Display.autoBrightnessEnabled,
                act: () => Display.autoBrightnessEnabled = !Display.autoBrightnessEnabled
            } : null, pickRow({
                id: "scale",
                icon: "text-size",
                title: qsTr("Text and button size"),
                detail: qsTr("Open apps change when you reopen them")
            }, Logic.scales.map((s, i) => ({
                        id: i,
                        title: s.title,
                        description: Logic.scaleDescription(s, Settings.defaultUserScaleFactor)
                    })), scale, i => Settings.userScaleFactor = Logic.scales[i].factor), pickRow({
                id: "timeout",
                icon: "timer",
                title: qsTr("Turn screen off after")
            }, Logic.screenTimeouts.map(t => ({
                        id: t.ms,
                        title: t.title
                    })), Settings.screenTimeout, ms => Settings.screenTimeout = ms), Display.rotationAvailable ? {
                id: "rotation",
                icon: "rotate",
                title: qsTr("Turn with the phone"),
                on: !Display.rotationLocked,
                act: () => Display.rotationLocked = !Display.rotationLocked
            } : null, Power.hasNavigationKeys ? {
                id: "navigationBar",
                icon: "minus",
                title: qsTr("Navigation bar"),
                detail: Settings.showNavigationBar ? qsTr("Swipe it for back, home and frames") : qsTr("Hidden: the phone's keys do its work"),
                on: Settings.showNavigationBar,
                act: () => Settings.showNavigationBar = !Settings.showNavigationBar
            } : null, !Display.refreshControls ? {
                // E-paper has no motion to reduce.
                id: "motion",
                icon: "wind",
                title: qsTr("Reduce motion"),
                detail: qsTr("Fades in place of slides and springs"),
                on: Settings.reduceMotion,
                act: () => Settings.reduceMotion = !Settings.reduceMotion
            } : null];
    }

    // E-paper (docs/design/EINK_MODE.md): the panel moves in its fast
    // waveform and rests in the one chosen here.
    function paperRows() {
        const section = qsTr("E-paper");
        return !Display.refreshControls ? [] : [pickRow({
                id: "resting",
                section: section,
                icon: "book",
                title: qsTr("When still"),
                detail: qsTr("Moving content always draws fast")
            }, restingModes, Display.restingRefreshMode, mode => Display.restingRefreshMode = mode),
            {
                id: "autoClear",
                section: section,
                icon: "clean",
                title: qsTr("Clear ghosting"),
                detail: qsTr("Flashes the screen clean after a lot of scrolling"),
                on: Display.autoClear,
                act: () => Display.autoClear = !Display.autoClear
            },
            {
                id: "refresh",
                section: section,
                icon: "refresh",
                title: qsTr("Refresh screen"),
                leaf: true,
                act: () => Display.fullRefresh()
            }
        ];
    }

    function nightRows() {
        const section = qsTr("Night light");
        const warmth = Logic.nightLightWarmth(Display.nightLightTemperature);
        const custom = Display.nightLightSchedule === "custom";
        return [
            {
                id: "nightLight",
                section: section,
                icon: "moon",
                title: qsTr("Night light"),
                detail: qsTr("Warmer light, easier on eyes and sleep"),
                on: Display.nightLightEnabled,
                act: () => Display.nightLightEnabled = !Display.nightLightEnabled
            },
            {
                id: "warmth",
                section: section,
                icon: "temperature",
                title: qsTr("Warmth"),
                level: warmth,
                // Off while Night light is, unless a schedule will turn it on.
                busy: !Display.nightLightEnabled && Display.nightLightSchedule === "off",
                // A warm front light has no colour temperature to show.
                value: Display.warmLightAvailable ? qsTr("%1%").arg(warmth) : qsTr("%1 K").arg(Logic.nightLightKelvin(warmth)),
                // As far as one step of the light's 100 K.
                step: 6,
                set: level => Display.nightLightTemperature = Logic.nightLightKelvin(level)
            },
            pickRow({
                id: "schedule",
                section: section,
                icon: "calendar",
                title: qsTr("Schedule")
            }, Logic.nightLightSchedules, Display.nightLightSchedule, id => Display.nightLightSchedule = id), custom ? timeRow("nightFrom", section, qsTr("Turns on"), Display.nightLightFrom, m => Display.setNightLightTimes(m, Display.nightLightTo)) : null, custom ? timeRow("nightTo", section, qsTr("Turns off"), Display.nightLightTo, m => Display.setNightLightTimes(Display.nightLightFrom, m)) : null];
    }

    function backRows() {
        const section = qsTr("Back screen");
        if (back("there", "false") !== "true")
            return [];
        const on = back("on", "true") === "true";
        const level = Number(back("brightness", "50"));
        const all = [
            {
                id: "backOn",
                section: section,
                icon: "phone",
                title: qsTr("Use the back screen"),
                detail: qsTr("The time, notifications, calls and music"),
                on: on,
                act: () => page.setBack("on", !on)
            }
        ];
        return !on ? all : all.concat([
            {
                id: "backLeaving",
                section: section,
                icon: "power",
                title: qsTr("When the main screen goes off"),
                on: back("leaving", "true") === "true",
                act: on => page.setBack("leaving", on)
            },
            {
                id: "backCharging",
                section: section,
                icon: "battery",
                title: qsTr("Always while charging"),
                on: back("charging", "false") === "true",
                act: on => page.setBack("charging", on)
            },
            pickRow({
                id: "backNotifications",
                section: section,
                icon: "bell",
                title: qsTr("Notifications")
            }, backNotifications, back("notifications", "title"), id => page.setBack("notifications", id)), pickRow({
                id: "backSeconds",
                section: section,
                icon: "timer",
                title: qsTr("Stays lit")
            }, [5, 10, 30, 60].map(n => ({
                        id: n,
                        title: qsTr("%n seconds", "", n)
                    })), Number(back("seconds", "10")), n => page.setBack("seconds", n)),
            {
                id: "backBrightness",
                section: section,
                icon: "sun",
                title: qsTr("Brightness"),
                from: 5,
                level: level,
                late: true,
                value: qsTr("%1%").arg(level),
                set: level => page.setBack("brightness", level)
            }
        ]);
    }

    function shadeRows() {
        const section = qsTr("Nightshade");
        const first = {
            id: "nightshade",
            section: section,
            icon: "alarm",
            title: qsTr("Nightshade"),
            detail: qsTr("A dim clock at night, on the charger"),
            on: Settings.nightshadeEnabled,
            act: () => Settings.nightshadeEnabled = !Settings.nightshadeEnabled
        };
        return !Settings.nightshadeEnabled ? [first] : [first, timeRow("shadeFrom", section, qsTr("Starts"), Settings.nightshadeFrom, m => Settings.nightshadeFrom = m), timeRow("shadeTo", section, qsTr("Ends"), Settings.nightshadeTo, m => Settings.nightshadeTo = m), pickRow({
                id: "shadeTint",
                section: section,
                icon: "palette",
                title: qsTr("Colour"),
                detail: qsTr("Red disturbs sleep least")
            }, Logic.nightshadeTints, Settings.nightshadeTint, id => Settings.nightshadeTint = id), ...Logic.nightshadeItems.map(item => ({
                        id: "shade-" + item.id,
                        section: section,
                        icon: ({
                                clock: "clock",
                                battery: "battery",
                                weather: "cloud-sun",
                                notifications: "bell"
                            })[item.id] || "show",
                        title: item.title,
                        on: Settings.nightshadeItems.indexOf(item.id) >= 0,
                        act: () => Settings.nightshadeItems = Logic.toggledItems(Settings.nightshadeItems, item.id)
                    }))];
    }

    objectName: "displayPage"
    title: qsTr("Display")
    rows: [].concat(screenRows(), paperRows(), nightRows(), backRows(), shadeRows()).filter(r => r)

    Component {
        id: timePicker

        TimePickerDialog {}
    }
}
