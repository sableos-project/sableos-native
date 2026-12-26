pragma Singleton
import QtQuick
import MarathonOS.Shell
import "Look.js" as Palette

// SableOS Native's look and navigation switches for Marathon's shell. Every
// hook in Marathon's QML (sable/docs/HOOKS.md) asks this object first, so
// with `on` false the shell is Marathon's own. Marathon's UI tests run with a
// stub that has it off.
QtObject {
    id: look

    readonly property bool on: true

    // The approved palette, which the apps have too: sable/apps/ui/Look.js.
    readonly property color black: Palette.black
    readonly property color heading: Palette.heading
    readonly property color raised: Palette.raised
    readonly property color line: Palette.line
    readonly property color muted: Palette.muted
    readonly property color ink: Palette.ink
    readonly property color accent: Palette.accent
    readonly property color outline: Palette.outline
    // Small red text and icons: a missed call.
    readonly property color alert: Palette.alert
    // Buttons that answer, and that end or decline.
    readonly property color call: Palette.call
    readonly property color danger: Palette.danger

    property FontLoader _light: FontLoader {
        source: Qt.resolvedUrl("../fonts/Phosphor-Light.ttf")
    }
    readonly property string iconFont: _light.name

    // Pages of Marathon's pager.
    readonly property int framesPage: 1
    readonly property int appsPage: 2

    // Frames is home. With nothing open it would be an empty page, so the
    // apps are home then.
    function homePage(openApps) {
        return openApps > 0 ? framesPage : appsPage;
    }

    // One design unit in px: the design is drawn for 412 units across.
    function dp(value) {
        return Math.round(value * Constants.scaleFactor);
    }

    readonly property real hairline: Math.max(1, Math.round(Constants.scaleFactor * 0.75))

    // The status bar's icons, texts and clock.
    readonly property int barIconSize: dp(22)
    readonly property real barTextSize: dp(16)
    readonly property real barClockSize: dp(19)

    // The app grid: six across on the square Q25, four on a tall phone.
    readonly property int gridColumns: Constants.isSquareScreen ? 6 : 4
    readonly property int gridRows: Math.max(3, Math.floor((Constants.screenHeight - Constants.statusBarHeight - Constants.safeAreaBottom - Constants.bottomBarHeight) / dp(84)))
    readonly property real launcherIconSize: dp(34)
    readonly property real labelSize: dp(13)

    // The Hub's Priority list: the senders the owner picked, as senderKey
    // names them. Here, because the Hub page and the peek share it.
    property var prioritySenders: _storedPriority()

    function _storedPriority() {
        // The PIN pad before /home is unlocked has no settings.
        if (Constants.noSession)
            return [];
        try {
            const senders = JSON.parse(SettingsManagerCpp.get("sable/hubPriority", "[]"));
            return Array.isArray(senders) ? senders : [];
        } catch (e) {
            return [];
        }
    }

    function senderKey(appId, title) {
        return appId + "|" + title;
    }

    function isPriority(appId, title) {
        return prioritySenders.indexOf(senderKey(appId, title)) >= 0;
    }

    function setPriority(appId, title, on) {
        const key = senderKey(appId, title);
        const others = prioritySenders.filter(sender => sender !== key);
        prioritySenders = on ? others.concat([key]) : others;
        SettingsManagerCpp.set("sable/hubPriority", JSON.stringify(prioritySenders));
    }

    // The Hub shows all that one person sent in one row, not each in its own.
    property bool groupsSenders: Constants.noSession || String(SettingsManagerCpp.get("sable/hubGroupSenders", true)) === "true"

    function setGroupsSenders(on) {
        groupsSenders = on;
        SettingsManagerCpp.set("sable/hubGroupSenders", on);
    }

    // The sound profiles, as crates/marathon-shell-native/src/sound_profiles.rs
    // plays them. All are for calls and alerts; music and alarms go on.
    readonly property var soundProfiles: [
        {
            id: "normal",
            glyph: "speaker-low",
            name: qsTr("Normal"),
            detail: qsTr("Rings and alerts at your volume")
        },
        {
            id: "loud",
            glyph: "speaker-high",
            name: qsTr("Loud"),
            detail: qsTr("Rings and alerts louder than in the others")
        },
        {
            id: "vibrate",
            glyph: "vibrate",
            name: qsTr("Vibrate only"),
            detail: qsTr("Vibrates for calls and alerts, no sound")
        },
        {
            id: "calls",
            glyph: "phone-call",
            name: qsTr("Phone calls only"),
            detail: qsTr("Calls ring, messages and alerts are silent")
        },
        {
            id: "silent",
            glyph: "speaker-slash",
            name: qsTr("All alerts off"),
            detail: qsTr("Nothing rings or vibrates, alarms still sound")
        },
        {
            id: "bedside",
            glyph: "moon",
            name: qsTr("Bedside"),
            detail: qsTr("Alarms only, and the screen at its dimmest")
        }
    ]
    // The PIN pad before /home is unlocked has no settings.
    // Counts up to have SableProfiles show them all. Not a signal: what calls
    // one of another file's is compiled with the wrong index.
    property int profilesAsked: 0

    readonly property var soundProfile: soundProfiles.find(p => !Constants.noSession && p.id === SettingsManagerCpp.audioProfile) || soundProfiles[0]

    // Marathon's own apps draw as plain line icons, without a tile.
    readonly property var _glyphs: ({
            "phone": "phone",
            "contacts": "address-book",
            "messages": "chat-circle-text",
            "email": "envelope",
            "calendar": "calendar-dots",
            "notes": "note-pencil",
            "clock": "clock",
            "shipwright-pacific": "globe",
            "camera": "camera",
            "gallery": "image",
            "music": "music-notes",
            "radio": "radio",
            "maps": "map-trifold",
            "files": "folder",
            "calculator": "calculator",
            "shoal-pilot": "sparkle",
            "shipwright-reef": "bag",
            "settings": "gear-six",
            "terminal": "terminal-window",
            "compass": "compass",
            "weather": "cloud-sun",
            "tasks": "check-square",
            "reader": "book-open",
            "printtogo": "printer",
            "vault": "vault",
            "spaces": "briefcase",
            "games": "game-controller"
        })

    // The app's glyph name, or "" for an app that keeps its own icon. A copy
    // in the Work space has the first app's.
    function glyph(appId) {
        return _glyphs[(appId || "").replace(/^work-/, "")] || "";
    }

    // The same for an icon file of an installed app, by the folder it is in.
    function glyphAt(path) {
        const found = /\/marathon-apps\/([^\/]+)\//.exec(path || "");
        return found ? glyph(found[1]) : "";
    }
}
