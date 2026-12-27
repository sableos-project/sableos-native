import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// The share panel at the Q25's size (SableShare.qml).
TestCase {
    id: tc

    name: "SableShare"
    when: windowShown

    // A folder for pictures; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        ShareSheet {
            id: sheet
        }
    }
    SignalSpy {
        id: chosen
        target: sheet
        signalName: "chosen"
    }

    function part(name) {
        return findChild(sheet, name);
    }

    function initTestCase() {
        win.requestActivate();
        tryCompare(win, "active", true);
    }

    function init() {
        chosen.clear();
        BluetoothManagerCpp.enabled = true;
        BluetoothManagerCpp.pairedDevices = [
            {
                address: "AA:BB:CC:DD:EE:FF",
                alias: "Pixel",
                icon: "bluetooth",
                connected: true,
                objectPush: true
            }
        ];
        sheet.open({
            title: "Share photo",
            count: 1,
            targets: [
                {
                    id: "messages",
                    name: "Messages",
                    glyph: "chat-circle"
                },
                {
                    id: "bluetooth",
                    name: "Bluetooth",
                    glyph: "bluetooth"
                }
            ]
        });
        wait(400);
    }

    function cleanup() {
        sheet.close(true);
        tryVerify(() => !sheet.visible);
    }

    function test_aRowForEachApp() {
        if (shots)
            grabImage(win.contentItem).save(shots + "/share.png");
        verify(part("sableSharePanel").x > 0);
        mouseClick(part("shareTarget-messages"));
        compare(chosen.signalArguments[0][0], "messages");
        verify(!sheet.shown);
    }

    function test_keys() {
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        verify(sheet.pickingDevice);
        wait(50);
        mouseClick(part("shareDevice-AA:BB:CC:DD:EE:FF"));
        compare(chosen.signalArguments[0][0], "bluetooth:AA:BB:CC:DD:EE:FF");
    }
}
