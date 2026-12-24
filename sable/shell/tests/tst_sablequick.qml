import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import Sailfish.Silica 1.0 as Silica
import "../../../shell/qml/components"

// Quick settings at the Q25's size.
TestCase {
    name: "SableQuick"
    when: windowShown

    Window {
        id: window

        width: 720
        height: 604
        visible: true
        color: "#1b1b3a"

        MarathonQuickSettings {
            id: qs

            width: 720
            height: drawnHeight
            maxHeight: 604
        }
        QtObject {
            id: shellStub

            property real maxQuickSettingsHeight: 604
        }
    }

    // A folder for pictures; none unless asked for.
    property string shots

    function initTestCase() {
        UIStore.shellRef = shellStub;
        SystemControlStore.isBluetoothOn = true;
        MPRIS2Controller.hasActivePlayer = true;
        MPRIS2Controller.trackTitle = "The Mysterious Affair";
        MPRIS2Controller.trackArtist = "Agatha Christie";
        UIStore.quickSettingsOpen = true;
        UIStore.quickSettingsHeight = 604;
        wait(300);
    }
    function cleanupTestCase() {
        UIStore.shellRef = null;
    }

    function texts(item) {
        let all = [];
        for (const c of item.children) {
            if (c.visible && c.text !== undefined && c.contentWidth !== undefined)
                all.push(c);
            all = all.concat(texts(c));
        }
        return all;
    }

    function test_theNamesAreLargeAndWhole() {
        const all = texts(qs);
        for (const name of ["Bluetooth", "Location", "Hotspot"]) {
            const label = all.find(t => t.text === name);
            verify(label, name);
            verify(!label.truncated, name);
            compare(label.font.pixelSize, 30);
        }
        for (const status of ["No device", "No network", "Data off"]) {
            const label = all.find(t => t.text === status);
            verify(label, status);
            verify(!label.truncated, status);
            compare(label.font.pixelSize, 25);
        }
        if (shots)
            grabImage(qs).save(shots + "/quicksettings.png");
    }
}
