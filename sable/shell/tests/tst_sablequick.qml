import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// Quick settings at the Q25's size (SableQuick.qml).
TestCase {
    id: tc

    name: "SableQuick"
    when: windowShown

    Window {
        id: win

        width: 720
        height: 666
        visible: true
        color: "black"

        MarathonQuickSettings {
            id: qs

            width: 720
            height: drawnHeight
            maxHeight: 666
        }
        QtObject {
            id: shellStub

            property real maxQuickSettingsHeight: 666
        }
    }
    SignalSpy {
        id: launched
        target: qs
        signalName: "launchApp"
    }
    SignalSpy {
        id: closed
        target: qs
        signalName: "closed"
    }

    // A folder for pictures; none unless asked for.
    property string shots
    property Item page

    function initTestCase() {
        UIStore.shellRef = shellStub;
        NotificationService.addNotification("messages", "Alex Rivera", "Are you coming tonight?", "message");
        NotificationService.addNotification("phone", "Priya Nair", "Missed call on Work, 09:12", "phone-x");
        page = findChild(qs, "sableQuick");
        verify(page);
        win.requestActivate();
        tryCompare(win, "active", true);
    }
    function init() {
        SessionStore.isLocked = false;
        SystemControlStore.isWifiOn = true;
        SystemControlStore.isCellularDataOn = true;
        SystemStatusStore.wifiConnected = true;
        SystemStatusStore.wifiNetwork = "Harbour";
        SystemStatusStore.carrier = "Personal";
        SystemStatusStore.dataType = "LTE";
        SystemControlStore.brightness = 60;
        NotificationService.clicked = [];
        NotificationService.dismissed = [];
        NotificationService.dismissedAll = false;
        MPRIS2Controller.hasActivePlayer = false;
        MPRIS2Controller.isPlaying = false;
        UIStore.quickSettingsOpen = true;
        UIStore.quickSettingsHeight = 666;
        tryCompare(qs, "height", 666);
        page.reset();
        findChild(qs, "shadeScroll").contentY = 0;
        qs.takeKeys();
        launched.clear();
        closed.clear();
        waitForRendering(qs);
    }
    function cleanupTestCase() {
        UIStore.shellRef = null;
    }

    function part(id) {
        const item = findChild(qs, "quick-" + id);
        verify(item, id);
        return item;
    }
    function detail(id) {
        return findChild(part("switch-" + id), "detail").text;
    }

    function test_whatItSays() {
        compare(detail("wifi"), "Harbour");
        compare(detail("cellular"), "Personal, LTE");
        compare(detail("bluetooth"), "Off");
        compare(detail("sound"), "Normal");
        // The six switches, the brightness and the newest message without a scroll.
        const last = part("message-2");
        verify(last.mapToItem(qs, 0, last.height).y <= 666);
        if (shots)
            grabImage(qs).save(shots + "/quick.png");
    }

    function test_aTapSwitchesAndItsArrowOpensThePage() {
        const wifi = part("switch-wifi");
        mouseClick(wifi, 60, wifi.height / 2);
        compare(SystemControlStore.isWifiOn, false);
        compare(detail("wifi"), "Off");
        mouseClick(wifi, wifi.width - 20, wifi.height / 2);
        compare(launched.count, 1);
        compare(launched.signalArguments[0][0].route, "wifi");
        compare(SystemControlStore.isWifiOn, false);
    }

    function test_soundAsksForTheProfile() {
        const asked = SableLook.profilesAsked;
        const sound = part("switch-sound");
        mouseClick(sound, 60, sound.height / 2);
        compare(SableLook.profilesAsked, asked + 1);
        compare(closed.count, 1);
    }

    function test_theOtherSwitchesUnfold() {
        verify(!findChild(qs, "quick-switch-location"));
        mouseClick(part("more"));
        tryVerify(() => findChild(qs, "quick-switch-location") !== null);
        verify(!findChild(qs, "quick-switch-silent"));
        verify(part("volume").visible);
        waitForRendering(qs);
        if (shots)
            grabImage(qs).save(shots + "/quick-more.png");
        page.reset();
        tryVerify(() => !part("volume").visible);
    }

    function test_theBrightnessFollowsAFinger() {
        const track = findChild(part("brightness"), "track");
        mousePress(track, track.width / 2, track.height / 2);
        fuzzyCompare(SystemControlStore.brightness, 50, 1);
        mouseMove(track, track.width - 2, track.height / 2);
        compare(SystemControlStore.brightness, 100);
        mouseRelease(track, track.width - 2, track.height / 2);
    }

    function test_theKeyboard() {
        keyClick(Qt.Key_Down);
        compare(page.at, "switch-wifi");
        keyClick(Qt.Key_Return);
        compare(SystemControlStore.isWifiOn, false);
        keyClick(Qt.Key_Right);
        compare(page.at, "switch-cellular");
        keyClick(Qt.Key_Down);
        compare(page.at, "switch-sound");
        for (let i = 0; i < 3 && page.at !== "brightness"; i++)
            keyClick(Qt.Key_Down);
        compare(page.at, "brightness");
        keyClick(Qt.Key_Right);
        compare(SystemControlStore.brightness, 65);
        keyClick(Qt.Key_Down);
        compare(page.at, "clear");
        keyClick(Qt.Key_Down);
        compare(page.at, "message-2");
        // Backspace goes back and takes no message with it.
        keyClick(Qt.Key_Backspace);
        compare(NotificationService.dismissed, []);
        compare(closed.count, 1);
        keyClick(Qt.Key_Delete);
        compare(NotificationService.dismissed, [2]);
        compare(page.at, "message-1");
        keyClick(Qt.Key_Return);
        compare(NotificationService.clicked, [1]);
        compare(closed.count, 2);
        keyClick(Qt.Key_Escape);
        compare(closed.count, 3);
    }

    function test_aSwipeDeletesAMessage() {
        const row = part("message-2");
        mouseDrag(row, 100, row.height / 2, 60, 0);
        compare(NotificationService.dismissed, []);
        mouseDrag(row, 100, row.height / 2, 500, 0);
        compare(NotificationService.dismissed, [2]);
        compare(NotificationService.clicked, []);
        mouseClick(part("clear"));
        compare(NotificationService.dismissedAll, true);
    }

    function test_lockedItKeepsTheMessages() {
        SessionStore.isLocked = true;
        tryVerify(() => findChild(qs, "quick-message-2") === null);
        verify(!part("clear").visible);
    }

    function test_whatIsPlaying() {
        MPRIS2Controller.trackTitle = "The Mysterious Affair";
        MPRIS2Controller.trackArtist = "Agatha Christie";
        MPRIS2Controller.hasActivePlayer = true;
        MPRIS2Controller.isPlaying = true;
        tryVerify(() => part("media").visible);
        compare(findChild(qs, "mediaTitle").text, "The Mysterious Affair");
        waitForRendering(qs);
        mouseClick(part("play"));
        compare(MPRIS2Controller.isPlaying, false);
    }
}
