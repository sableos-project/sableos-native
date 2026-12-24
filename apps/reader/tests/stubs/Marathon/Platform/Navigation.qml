pragma Singleton
import QtQuick

// The shell opening apps, kept for the tests to look at.
QtObject {
    property var opened: []

    function launchAppWithRoute(app, route, params) {
        opened = opened.concat([[app, route, params]]);
        return true;
    }
}
