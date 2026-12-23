import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// The PIN pad after a restart, as large as the lock screen's.
TestCase {
    id: tc

    name: "SableHomeUnlock"
    when: windowShown

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        MarathonHomeUnlock {
            id: pad

            anchors.fill: parent
            hardwareKeyboard: true
            unlock: QtObject {
                property bool busy: false

                signal rejected
                signal opened
            }
        }
    }

    function box(name) {
        const item = findChild(pad, name);
        verify(item, name);
        const at = item.mapToItem(win.contentItem, 0, 0);
        return Qt.rect(at.x, at.y, item.width, item.height);
    }

    function test_theKeysAreLargeAndFit() {
        tryVerify(() => pad.lift === 1);
        verify(box("key1").width >= 96, box("key1").width);
        verify(box("unlockLine").y >= 0, box("unlockLine").y);
        verify(box("key1").y > box("unlockLine").y + box("unlockLine").height);
        verify(box("key0").y + box("key0").height <= win.height);
    }

    function test_oneLineSaysWhatMatters() {
        const line = findChild(pad, "unlockLine");
        compare(line.text, "Enter PIN");
        verify(line.visible);
        pad.type("1");
        verify(!line.visible);
        pad.unlock.rejected();
        verify(line.visible);
        verify(line.text !== "Enter PIN");
    }
}
