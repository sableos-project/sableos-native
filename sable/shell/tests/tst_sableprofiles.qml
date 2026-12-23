import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell

TestCase {
    id: tc

    name: "SableProfiles"
    when: windowShown

    // A folder for a picture; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        SableDock {
            id: dock

            anchors.bottom: parent.bottom
            width: 720
            currentPage: 0
        }
        SableHomeHeader {
            id: header

            y: Constants.statusBarHeight + 7
            x: 24
            width: 672
        }
        SableProfiles {
            id: picker

            anchors.fill: parent
            anchors.topMargin: Constants.statusBarHeight
        }
    }

    SignalSpy {
        id: closed
        target: picker
        signalName: "closed"
    }

    function init() {
        SettingsManagerCpp.audioProfile = "normal";
        Display.brightness = 0.6;
        Display.autoBrightness = true;
        AudioManagerCpp.alertsPlayed = 0;
        picker.close();
        closed.clear();
        win.requestActivate();
        tryVerify(() => win.active);
        // The first key after the start needs a window that is on screen.
        waitForRendering(win.contentItem, 500);
    }

    function test_theSpeakerOverFramesShowsThem() {
        if (shots !== "") {
            WeatherClient.forecast = WeatherClient.sample();
            dock.totalPages = 2;
            dock.currentPage = -1;
            wait(200);
            grabImage(win.contentItem).save(shots + "/home.png");
            dock.totalPages = 1;
        }
        mouseClick(findChild(header, "homeProfile"));
        verify(picker.open);
        const list = findChild(picker, "profileList");
        compare(list.count, 6);
        compare(list.currentIndex, 0);
        verify(list.contentHeight <= list.height + 1, "all six fit on the Q25");
        if (shots !== "") {
            wait(200);
            grabImage(win.contentItem).save(shots + "/profiles.png");
        }
    }

    function test_theTrackpadAndEnterUseOne() {
        picker.show();
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(SettingsManagerCpp.audioProfile, "vibrate");
        compare(findChild(header, "homeProfileIcon").name, "vibrate");
        verify(!picker.open);
        compare(closed.count, 1);
        compare(AudioManagerCpp.alertsPlayed, 1);
        picker.show();
        compare(findChild(picker, "profileList").currentIndex, 2);
    }

    function test_aFirstLetterUsesOneAndBackNone() {
        picker.show();
        keyClick("p");
        compare(SettingsManagerCpp.audioProfile, "calls");
        picker.show();
        keyClick("q");
        verify(picker.open);
        keyClick(Qt.Key_Escape);
        verify(!picker.open);
        compare(SettingsManagerCpp.audioProfile, "calls");
    }

    function test_aTouchUsesOneAndBesideItNone() {
        picker.show();
        mouseClick(findChild(picker, "profile-silent"));
        compare(SettingsManagerCpp.audioProfile, "silent");
        picker.show();
        mouseClick(picker, 300, 10);
        verify(!picker.open);
        compare(SettingsManagerCpp.audioProfile, "silent");
    }

    function test_bedsideDimsAndGivesTheBrightnessBack() {
        SettingsManagerCpp.audioProfile = "bedside";
        verify(Display.brightness < 0.05);
        verify(!Display.autoBrightness);
        SettingsManagerCpp.audioProfile = "loud";
        compare(Display.brightness, 0.6);
        verify(Display.autoBrightness);
        // Only once: a brightness set later stays.
        Display.brightness = 0.3;
        SettingsManagerCpp.audioProfile = "normal";
        compare(Display.brightness, 0.3);
    }

    function test_anUnknownProfileShowsAsNormal() {
        SettingsManagerCpp.audioProfile = "party";
        compare(SableLook.soundProfile.id, "normal");
    }

    function test_glyphsAreInTheFont() {
        const icon = createTemporaryQmlObject("import MarathonOS.Shell; GlyphIcon {}", tc);
        for (const p of SableLook.soundProfiles) {
            icon.name = p.glyph;
            verify(icon.text !== "", p.id);
        }
        for (const app of ["contacts", "compass", "weather", "tasks", "reader", "printtogo", "vault", "spaces", "work-notes"]) {
            icon.name = SableLook.glyph(app);
            verify(icon.text !== "", app);
        }
    }
}
