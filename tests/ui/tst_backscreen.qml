import QtQuick
import QtTest
import MarathonOS.Shell
import "../../shell/qml/components"

TestCase {
    id: testCase

    name: "BackScreen"
    when: windowShown
    width: 410
    height: 502
    visible: true

    Component {
        id: keepers

        BackScreenKeeper {
            property int silenced: 0

            property var asked: []

            onSilenceAsked: silenced++
            onAnswerAsked: asked.push("answer")
            onDeclineAsked: asked.push("decline")
        }
    }
    Component {
        id: faces

        BackScreenFace {
            width: 410
            height: 502
        }
    }

    function init() {
        SettingsManagerCpp.store = {};
        BackScreen.available = true;
        BackScreen.shown = null;
        BackScreen.hidden = 0;
        Display.screenOn = true;
        SessionStore.isLocked = true;
        Power.isPluggedIn = false;
        Power.wakelocks = [];
        MPRIS2Controller.hasActivePlayer = false;
        MPRIS2Controller.calls = [];
        NotificationService.isDndEnabled = false;
        AlarmManagerCpp.activeAlarms = [];
        AlarmManagerCpp.snoozed = [];
        AppModel.names = {
            messages: "Messages"
        };
    }

    function cleanup() {
        AppModel.names = {};
        Display.screenOn = true;
    }

    function notify(title) {
        NotificationService.notificationReceived({
            appId: "messages",
            title: title,
            body: "At eight?",
            alerts: true
        });
    }

    function test_aNotificationLightsIt() {
        const keeper = createTemporaryObject(keepers, testCase);
        notify("Maya");
        const note = BackScreen.shown.note;
        compare([note.app, note.title, note.body, note.more], ["Messages", "Maya", "", 0]);
        compare(Power.wakelocks, ["back-screen"]);
        notify("Devon");
        compare(BackScreen.shown.note.title, "Devon");
        compare(BackScreen.shown.note.more, 1);
        compare(BackScreen.hidden, 0);

        SessionStore.isLocked = false;
        compare(BackScreen.shown, null);
        compare(Power.wakelocks, []);
        // In use too: it may lie on its face.
        notify("Maya");
        compare(BackScreen.shown.note.more, 0);
        keeper.dark();
        compare(keeper.note, null);
        SettingsManagerCpp.set("backScreen/without", "phone,messages");
        notify("Maya");
        compare(BackScreen.shown, null);
    }

    function test_itsChoices() {
        createTemporaryObject(keepers, testCase);
        compare(SettingsManagerCpp.store["backScreen/there"], "true");
        SettingsManagerCpp.set("backScreen/notifications", "all");
        SettingsManagerCpp.set("backScreen/brightness", "100");
        notify("Maya");
        compare(BackScreen.shown.note.body, "At eight?");
        compare(BackScreen.brightness, 255);
        SessionStore.isLocked = false;
        SessionStore.isLocked = true;

        SettingsManagerCpp.set("backScreen/notifications", "none");
        notify("Maya");
        compare(BackScreen.shown, null);
        SettingsManagerCpp.set("backScreen/on", "false");
        Display.screenOn = false;
        compare(BackScreen.shown, null);
    }

    function test_theTimeAsTheMainScreenGoesOff() {
        const keeper = createTemporaryObject(keepers, testCase);
        SettingsManagerCpp.set("backScreen/seconds", "0.05");
        Display.screenOn = false;
        compare(BackScreen.shown.time, "07:00");
        compare(BackScreen.shown.percent, "82%");
        compare(BackScreen.shown.note, null);
        tryCompare(BackScreen, "shown", null);

        // On the charger, for as long as it is there.
        Display.screenOn = true;
        SettingsManagerCpp.set("backScreen/charging", "true");
        Power.isPluggedIn = true;
        Display.screenOn = false;
        wait(100);
        verify(BackScreen.shown !== null);
        verify(keeper.resting);
        Power.isPluggedIn = false;
        compare(BackScreen.shown, null);
    }

    function test_aTouchWakesItWhileTheMainScreenIsOff() {
        const keeper = createTemporaryObject(keepers, testCase);
        verify(!BackScreen.awaited);
        SettingsManagerCpp.set("backScreen/seconds", "0.05");
        notify("Maya");
        Display.screenOn = false;
        verify(!BackScreen.awaited);
        tryCompare(BackScreen, "shown", null);
        verify(BackScreen.awaited);

        // What came is still told, until a tap puts it away.
        SettingsManagerCpp.set("backScreen/seconds", "10");
        BackScreen.touched("wake");
        compare(BackScreen.shown.note.title, "Maya");
        verify(!BackScreen.awaited);
        BackScreen.touched("tap");
        compare(BackScreen.shown.note, null);

        keeper.dark();
        verify(BackScreen.awaited);
        SettingsManagerCpp.set("backScreen/touch", "false");
        Display.screenOn = true;
        verify(!BackScreen.awaited);
        SettingsManagerCpp.set("backScreen/leaving", "false");
        Display.screenOn = false;
        verify(!BackScreen.awaited);
    }

    function test_aCallUntilItIsTaken() {
        const keeper = createTemporaryObject(keepers, testCase, {
            caller: "Maya Chen",
            line: "SIM 2"
        });
        keeper.ringing = true;
        compare(BackScreen.shown.call.name, "Maya Chen");
        verify(BackScreen.shown.call.line.endsWith("SIM 2"));
        BackScreen.touched("tap");
        compare(keeper.silenced, 1);
        verify(BackScreen.shown.call.answers);
        BackScreen.touched("answer");
        BackScreen.touched("decline");
        compare(keeper.asked, ["answer", "decline"]);
        compare(keeper.silenced, 1);
        keeper.ringing = false;
        compare(BackScreen.shown, null);
    }

    function test_anAlarm() {
        const keeper = createTemporaryObject(keepers, testCase);
        AlarmManagerCpp.activeAlarms = [
            {
                id: "one",
                label: "Bus",
                time: "07:00"
            }
        ];
        compare(BackScreen.shown.call.name, "Bus");
        compare(BackScreen.shown.call.icon, "alarm");
        BackScreen.touched("tap");
        compare(AlarmManagerCpp.snoozed, ["one"]);
        AlarmManagerCpp.activeAlarms = [];
        compare(BackScreen.shown, null);
        verify(!keeper.lit);
    }

    function test_alongWithTheMainScreen() {
        createTemporaryObject(keepers, testCase);
        SettingsManagerCpp.set("backScreen/leaving", "false");
        Display.screenOn = false;
        Display.screenOn = true;
        compare(BackScreen.shown, null);
        SettingsManagerCpp.set("backScreen/along", "true");
        Display.screenOn = false;
        compare(BackScreen.shown, null);
        Display.screenOn = true;
        verify(BackScreen.shown !== null);
    }

    function test_aKeyAndMusic() {
        MPRIS2Controller.hasActivePlayer = true;
        MPRIS2Controller.trackTitle = "Nightswimming";
        MPRIS2Controller.trackArtist = "R.E.M.";
        const keeper = createTemporaryObject(keepers, testCase);
        SessionStore.isLocked = false;
        keeper.toggle();
        compare(BackScreen.shown.media.title, "Nightswimming");
        BackScreen.touched("next");
        BackScreen.touched("playpause");
        compare(MPRIS2Controller.calls, ["next", "playPause"]);
        verify(BackScreen.shown !== null);
        keeper.toggle();
        compare(BackScreen.shown, null);
        MPRIS2Controller.isPlaying = false;
    }

    function test_theFace_data() {
        const base = {
            time: "18:42",
            date: "Friday, December 25",
            battery: 82,
            percent: "82%",
            charging: true
        };
        return [
            {
                tag: "clock",
                add: {},
                seen: ["clock"],
                not: ["note", "media", "call"]
            },
            {
                tag: "hands",
                add: {
                    face: "hands",
                    at: [18, 42],
                    weather: "18°, Partly cloudy"
                },
                seen: ["clock", "hands", "date", "weather"],
                not: ["time", "stacked", "note"]
            },
            {
                tag: "stacked",
                add: {
                    face: "stacked",
                    at: [18, 42],
                    weather: "18°, Partly cloudy"
                },
                seen: ["clock", "stacked", "date", "weather"],
                not: ["time", "hands", "note"]
            },
            {
                // What there is to tell comes first.
                tag: "handsWithNote",
                add: {
                    face: "hands",
                    at: [18, 42],
                    weather: "18°",
                    note: {
                        app: "Messages",
                        title: "Maya Chen",
                        body: "",
                        more: 0
                    }
                },
                seen: ["time", "note"],
                not: ["hands", "weather"]
            },
            {
                tag: "note",
                add: {
                    note: {
                        app: "Messages",
                        title: "Maya Chen",
                        body: "Heading out, see you at 8. Saved a spot near the back, by the window.",
                        more: 2
                    }
                },
                seen: ["clock", "note"],
                not: ["media", "call"]
            },
            {
                tag: "media",
                add: {
                    media: {
                        title: "Nightswimming",
                        artist: "R.E.M.",
                        playing: true
                    }
                },
                seen: ["clock", "media"],
                not: ["note", "call"]
            },
            {
                tag: "call",
                add: {
                    call: {
                        name: "Maya Chen",
                        line: "Incoming call · SIM 2",
                        hint: "Tap to silence"
                    }
                },
                seen: ["call"],
                not: ["clock"]
            }
        ].map(d => Object.assign(d, {
                content: Object.assign({}, base, d.add)
            }));
    }

    function test_theFace(data) {
        const face = createTemporaryObject(faces, testCase, {
            content: data.content
        });
        data.seen.forEach(name => verify(findChild(face, name).visible, name));
        data.not.forEach(name => verify(!findChild(face, name).visible, name));
    }

    function test_aCallsButtonsAreHeld() {
        const face = createTemporaryObject(faces, testCase, {
            content: {
                call: {
                    name: "Maya Chen",
                    line: "Incoming call",
                    hint: "Hold a button, or tap to silence",
                    answers: true
                }
            }
        });
        const told = [];
        face.touched.connect(what => told.push(what));
        waitForRendering(face);
        const button = findChild(face, "answer");
        verify(button.y + button.height <= face.height);
        mouseClick(button);
        compare(told, []);
        mousePress(button);
        tryCompare(told, "length", 1);
        mouseRelease(button);
        compare(told, ["answer"]);
        // An alarm has none.
        face.content = {
            call: {
                name: "Bus",
                line: "Alarm",
                hint: ""
            }
        };
        verify(!findChild(face, "answers").visible);
    }

    function test_theFacesButtons() {
        const face = createTemporaryObject(faces, testCase, {
            content: {
                time: "18:42",
                media: {
                    title: "Nightswimming",
                    artist: "R.E.M.",
                    playing: false
                }
            }
        });
        const told = [];
        face.touched.connect(what => told.push(what));
        waitForRendering(face);
        mouseClick(findChild(face, "next"));
        mouseClick(face, 205, 60);
        compare(told, ["next", "tap"]);
    }
}
