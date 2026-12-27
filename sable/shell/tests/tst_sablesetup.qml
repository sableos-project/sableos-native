import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell

// SableOS's first setup at the Q25's size (SableSetup.qml).
TestCase {
    id: tc

    name: "SableSetup"
    when: windowShown

    // A folder for pictures; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        Item {
            id: room
            anchors.fill: parent
        }
    }
    Component {
        id: page
        Item {
            property string pin
            property string enteredPin: "123456"
            signal done
        }
    }
    Component {
        id: setupComponent
        SableSetup {
            onlinePage: page
            passcodePage: page
            fingerprintPage: page
            sizePage: page
        }
    }
    SignalSpy {
        id: finished
        signalName: "setupComplete"
    }

    function initTestCase() {
        win.requestActivate();
        tryCompare(win, "active", true);
    }

    function init() {
        Network.wifiAvailable = true;
        Security.hasQuickPIN = false;
        Security.hasFingerprintReader = false;
        Modem.sims = [];
        Modem.callLog = [];
        SettingsManagerCpp.firstRunComplete = false;
        SettingsManagerCpp.language = "";
    }

    function cleanupTestCase() {
        Modem.sims = [];
    }

    function make() {
        const setup = createTemporaryObject(setupComponent, room);
        finished.clear();
        finished.target = setup;
        setup.forceActiveFocus();
        return setup;
    }

    function part(setup, name) {
        return findChild(setup, name);
    }

    function test_oneSim() {
        const setup = make();
        compare(setup.steps, ["language", "online", "passcode", "size", "keys"]);
        compare(part(setup, "setupCount").text, "1 of 5");
        tryCompare(setup, "activeFocus", true);
        keyClick(Qt.Key_Down);
        compare(SettingsManagerCpp.language, SettingsManagerCpp.availableLanguages[1].code);
        keyClick(Qt.Key_Return);
        compare(setup.step, "online");
        part(setup, "setupBorrowed").item.done();
        tryCompare(setup, "step", "passcode");
        part(setup, "setupBorrowed").item.done();
        tryCompare(setup, "step", "size");
        compare(setup.pin, "123456");
        keyClick(Qt.Key_Escape);
        compare(setup.step, "passcode");
        part(setup, "setupBorrowed").item.done();
        tryCompare(setup, "step", "size");
        part(setup, "setupBorrowed").item.done();
        tryCompare(setup, "step", "keys");
        compare(part(setup, "setupNext").label, "Start");
        keyClick(Qt.Key_Return);
        compare(finished.count, 1);
        verify(SettingsManagerCpp.firstRunComplete);
    }

    function test_twoSims() {
        Network.wifiAvailable = false;
        Security.hasQuickPIN = true;
        Modem.sims = [
            {
                slot: 1,
                operator: "Harbour Mobile",
                name: "",
                color: 0
            },
            {
                slot: 2,
                operator: "Northline",
                name: "Work",
                color: 2
            }
        ];
        const setup = make();
        compare(setup.steps, ["language", "sims", "size", "keys"]);
        mouseClick(part(setup, "setupNext"));
        compare(setup.step, "sims");
        wait(50);
        if (shots !== "")
            grabImage(room).save(shots + "/setup-sims.png");
        mouseClick(part(setup, "setup-calls0"));
        mouseClick(part(setup, "setup-data2"));
        compare(Modem.callLog, ["calls 0", "data 2"]);
        const name = part(setup, "setupSimName1");
        compare(name.text, "SIM 1");
        mouseClick(name);
        keySequence("P");
        keyClick(Qt.Key_Return);
        compare(Modem.callLog[2], "label 1 p 1");
        mouseClick(part(setup, "setupBack"));
        compare(setup.step, "language");
        verify(!part(setup, "setupBack").visible);
    }
}
