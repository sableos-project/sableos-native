import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.Configuration 1.0
import Nemo.DBus 2.0
import Nemo.KeepAlive 1.2
import "sable/ui"

// Compass: the heading the shell reads from the phone's magnetic field, on a
// dial that stays level. It reads only while the app is in front.
ApplicationWindow {
    id: root

    property bool allowed: false
    property bool available: true
    property real magnetic: -1
    property bool calibrated: false
    property var up: ({
            x: 0,
            y: 0,
            z: 1
        })
    // How far north on a compass is from true north here, once known.
    property var declination: null
    property string declinationFor
    property bool declinationFailed: false
    property QtObject trueNorth: ConfigurationValue {
        key: "/apps/compass/trueNorth"
        defaultValue: false
    }
    readonly property bool reading: allowed && Application.state === Qt.ApplicationActive

    function start() {
        if (Permissions.hasPermission(appId, "sensors"))
            allowed = true;
        else
            Permissions.requestPermission(appId, "sensors");
    }

    function findNorth() {
        declinationFailed = false;
        tools.ask("Declination", "", [], (degrees, place) => {
            root.declination = degrees;
            root.declinationFor = place;
        }, () => root.declinationFailed = true);
    }

    appId: "compass"
    Component.onCompleted: {
        start();
        if (trueNorth.value)
            findNorth();
    }
    onReadingChanged: {
        if (reading) {
            sensor.call("HasCompass", [], yes => root.available = yes, () => root.available = false);
            sensor.call("StartCompass", []);
        } else {
            sensor.call("StopCompass", []);
        }
    }

    Connections {
        target: Permissions

        function onPermissionGranted(appId, permission) {
            if (appId === root.appId && permission === "sensors")
                root.allowed = true;
        }
    }
    DBusInterface {
        id: sensor

        function headingChanged(heading, calibrated) {
            root.magnetic = heading;
            root.calibrated = calibrated;
        }
        function upChanged(x, y, z) {
            root.up = {
                x: x,
                y: y,
                z: z
            };
        }

        service: "org.marathonos.Shell"
        path: "/org/marathonos/Shell/Sensor"
        iface: "org.marathonos.Shell.Sensor1"
        signalsEnabled: true
    }
    Service {
        id: tools

        name: "Tools"
    }
    DisplayBlanking {
        preventBlanking: root.reading
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: qsTr("Compass")
                icon.source: "image://theme/icon-l-location"
            }
        }
    }
    initialPage: Component {
        CompassPage {
            app: root
        }
    }
}
