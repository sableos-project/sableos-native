import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

TestCase {
    id: tc

    name: "SablePin"
    when: windowShown

    Window {
        id: win

        width: 720
        height: 720
        visible: true

        MarathonPinScreen {
            id: pinScreen
        }
    }

    function init() {
        pinScreen.show();
        pinScreen.error = "";
    }

    function box(name) {
        const item = findChild(pinScreen, name);
        verify(item, name);
        const at = item.mapToItem(win.contentItem, 0, 0);
        return Qt.rect(at.x, at.y, item.width, item.height);
    }

    // Large keys, all between the status bar and the footer.
    function test_theKeysAreLargeAndFit() {
        tryCompare(pinScreen, "opacity", 1);
        const first = box("key1"), last = box("key0");
        verify(first.width >= 96, first.width);
        verify(box("pinLine").y >= Constants.statusBarHeight, box("pinLine").y);
        verify(first.y > box("pinLine").y + box("pinLine").height);
        verify(last.y + last.height <= box("pinCancel").y + 2, last.y + last.height);
    }

    // The one line: the title, then the dots, then what went wrong.
    function test_oneLineSaysWhatMatters() {
        const line = findChild(pinScreen, "pinLine");
        compare(line.text, "Enter PIN");
        verify(line.visible);
        pinScreen.handleInput("1");
        verify(!line.visible);
        pinScreen.pin = "";
        pinScreen.error = "Wrong PIN";
        verify(line.visible);
        compare(line.text, "Wrong PIN");
    }
}
