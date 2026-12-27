import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

// The permission sheet at the Q25's size (SablePermission.qml).
TestCase {
    id: tc

    name: "SablePermission"
    when: windowShown

    // A folder for pictures; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        PermissionDialog {
            id: dialog
        }
    }

    function part(name) {
        return findChild(dialog, name);
    }

    function initTestCase() {
        win.requestActivate();
        tryCompare(win, "active", true);
    }

    function init() {
        AppModel.names = {
            "maps": "Maps"
        };
        PermissionManager.currentAppId = "maps";
        PermissionManager.currentOptions = {};
        PermissionManager.currentPermissions = ["location"];
        PermissionManager.responses = [];
        PermissionManager.promptActive = true;
        wait(250);
    }

    function cleanup() {
        PermissionManager.promptActive = false;
        wait(250);
    }

    function test_theQuestionNamesTheAppAndWhatItAsks() {
        verify(part("permissionQuestion").text.startsWith("Let Maps use your "));
        verify(part("permissionSheet").height < dialog.height / 2);
        if (shots)
            grabImage(win.contentItem).save(shots + "/permission.png");
    }

    function test_neverAndAllow() {
        mouseClick(part("denyButton"));
        compare(PermissionManager.responses, [[false, false, false, false]]);
        PermissionManager.responses = [];
        mouseClick(part("allowButton"));
        compare(PermissionManager.responses, [[true, false, false, false]]);
        verify(part("onceButton") === null);
    }

    function test_androidCanAllowJustOnce() {
        PermissionManager.currentOptions = {
            "once": true
        };
        wait(50);
        mouseClick(part("onceButton"));
        compare(PermissionManager.responses, [[true, true, false, false]]);
    }

    function test_keysStartOnTheSafeAnswer() {
        keyClick(Qt.Key_Return);
        compare(PermissionManager.responses, [[false, false, false, false]]);
        PermissionManager.responses = [];
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Return);
        compare(PermissionManager.responses, [[true, false, false, false]]);
    }
}
