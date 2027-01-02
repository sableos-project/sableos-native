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

            onSilenceAsked: silenced++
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

    function test_aNotificationLightsItWhileLocked() {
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
        notify("Maya");
        compare(BackScreen.shown, null);
        verify(!keeper.lit);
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

    function test_aCallUntilItIsTaken() {
        SettingsManagerCpp.set("backScreen/touch", "true");
        SettingsManagerCpp.set("backScreen/leaving", "false");
        const keeper = createTemporaryObject(keepers, testCase, {
            caller: "Maya Chen",
            line: "SIM 2"
        });
        Display.screenOn = false;
        keeper.ringing = true;
        compare(BackScreen.shown.call.name, "Maya Chen");
        verify(BackScreen.shown.call.line.endsWith("SIM 2"));
        BackScreen.touched("tap");
        compare(keeper.silenced, 1);
        keeper.ringing = false;
        compare(BackScreen.shown, null);
    }

    function test_aKeyAndMusic() {
        SettingsManagerCpp.set("backScreen/touch", "true");
        MPRIS2Controller.hasActivePlayer = true;
        MPRIS2Controller.trackTitle = "Nightswimming";
        MPRIS2Controller.trackArtist = "R.E.M.";
        const keeper = createTemporaryObject(keepers, testCase);
        SessionStore.isLocked = false;
        keeper.toggle();
        compare(BackScreen.shown.media.title, "Nightswimming");
        verify(!BackScreen.shown.touchEnabled);
        BackScreen.touched("next");
        compare(MPRIS2Controller.calls, []);
        Display.screenOn = false;
        verify(BackScreen.shown.touchEnabled);
        BackScreen.touched("next");
        BackScreen.touched("playpause");
        compare(MPRIS2Controller.calls, ["next", "playPause"]);
        verify(BackScreen.shown !== null);
        keeper.toggle();
        compare(BackScreen.shown, null);
        MPRIS2Controller.isPlaying = false;
    }

    function test_rearFailureReleasesWakeLockAndStopsRefresh() {
        const keeper = createTemporaryObject(keepers, testCase);
        verify(keeper.light());
        verify(keeper.lit);
        compare(BackScreen.shown.touchEnabled, false);
        compare(Power.wakelocks, ["back-screen"]);
        BackScreen.failed();
        verify(!keeper.lit);
        verify(keeper.failureLatched);
        compare(Power.wakelocks, []);
        compare(BackScreen.shown, null);
        compare(BackScreen.hidden, 1);
        verify(!keeper.light());
        verify(!keeper.lit);
        compare(BackScreen.shown, null);
    }

    function test_rearTouchDefaultAndFrontDisplayGate() {
        const keeper = createTemporaryObject(keepers, testCase);
        Display.screenOn = false;
        verify(keeper.lit);
        verify(!BackScreen.shown.touchEnabled);
        SettingsManagerCpp.set("backScreen/touch", "true");
        keeper.light();
        verify(BackScreen.shown.touchEnabled);
        Display.screenOn = true;
        verify(!BackScreen.shown.touchEnabled);
        SettingsManagerCpp.set("backScreen/touch", "false");
        Display.screenOn = false;
        verify(!BackScreen.shown.touchEnabled);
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

    function test_theFacesButtons() {
        const face = createTemporaryObject(faces, testCase, {
            content: {
                time: "18:42",
                touchEnabled: true,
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
        const target = findChild(face, "next");
        const center = target.mapToItem(face, target.width / 2, target.height / 2);
        face.tapAt(center.x / (face.width - 1), center.y / (face.height - 1));
        face.tapAt(-1, 0.5);
        compare(told, ["next", "tap", "next"]);
        face.content = Object.assign({}, face.content, {
            touchEnabled: false
        });
        face.tapAt(0.5, 0.1);
        compare(told, ["next", "tap", "next"]);
    }
}
