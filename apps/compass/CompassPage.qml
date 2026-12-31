import QtQuick
import Sailfish.Silica 1.0
import "Heading.js" as Heading
import "sable/ui"
import "sable/ui/Look.js" as Look

// The dial, and the heading in degrees and words beside it, or under it on
// a tall screen. T for true north, H to hold the reading, C to calibrate, L for
// the spirit level.
SablePage {
    id: page

    property var app
    readonly property bool tall: height > width
    readonly property bool knownNorth: app.trueNorth.value === true && app.declination !== null
    readonly property bool known: app.magnetic >= 0
    readonly property real live: Heading.wrap(app.magnetic + (knownNorth ? app.declination : 0))
    property bool held: false
    property real kept: 0
    property var keptUp: null
    readonly property real heading: held ? kept : live

    objectName: "compassPage"

    function act(id) {
        switch (id) {
        case "north":
            app.trueNorth.value = !app.trueNorth.value;
            if (app.trueNorth.value)
                app.findNorth();
            break;
        case "hold":
            kept = live;
            keptUp = app.up;
            held = !held && known;
            break;
        case "level":
            pageStack.push(Qt.resolvedUrl("LevelPage.qml"), {
                app: app
            });
            break;
        case "calibrate":
            pageStack.push(Qt.resolvedUrl("CalibratePage.qml"), {
                app: app
            });
        }
    }

    function status() {
        if (!app.allowed)
            return qsTr("Compass needs the motion sensors. Allow it in Settings, under this app.");
        if (!app.available)
            return qsTr("This phone gives no compass reading.");
        if (!known)
            return qsTr("Turn the phone slowly all the way round so it can find north.");
        if (held)
            return qsTr("Held. Press H to go on.");
        if (app.trueNorth.value && !knownNorth)
            return app.declinationFailed ? qsTr("Magnetic north. True north needs a place: open Weather once.") : qsTr("Magnetic north. Looking up true north.");
        const north = knownNorth ? qsTr("True north") : qsTr("Magnetic north");
        return app.calibrated ? north : qsTr("%1. Not sure of it: press C to calibrate").arg(north);
    }

    keyed: event => {
        const id = {
            [Qt.Key_T]: "north",
            [Qt.Key_H]: "hold",
            [Qt.Key_Space]: "hold",
            [Qt.Key_C]: "calibrate",
            [Qt.Key_L]: "level"
        }[event.key];
        if (!id || event.isAutoRepeat)
            return false;
        act(id);
        return true;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Compass")
    }
    Grid {
        anchors.horizontalCenter: parent.horizontalCenter
        y: title.height + (bar.y - title.height - height) / 2
        columns: page.tall ? 1 : 2
        spacing: (page.tall ? 34 : 20) * page.u
        horizontalItemAlignment: Grid.AlignHCenter
        verticalItemAlignment: Grid.AlignVCenter

        Item {
            width: (page.tall ? 320 : 214) * page.u
            height: width + 14 * page.u

            Dial {
                id: dial

                objectName: "dial"
                y: 14 * page.u
                width: parent.width
                height: width
                north: page.known || page.held ? Look.accent : Look.muted
                heading: page.heading
                up: page.held && page.keptUp ? page.keptUp : page.app.up
            }
            // Straight ahead.
            Canvas {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 18 * page.u
                height: 12 * page.u
                onPaint: {
                    const c = getContext("2d");
                    c.fillStyle = Look.ink;
                    c.moveTo(0, 0);
                    c.lineTo(width, 0);
                    c.lineTo(width / 2, height);
                    c.fill();
                }
            }
        }
        Column {
            width: (page.tall ? 340 : 150) * page.u

            Text {
                objectName: "degrees"
                width: parent.width
                horizontalAlignment: page.tall ? Text.AlignHCenter : Text.AlignLeft
                text: page.known || page.held ? Heading.whole(page.heading) + "°" : "–"
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: (page.tall ? 84 : 64) * page.u
                font.weight: Font.ExtraLight
            }
            Text {
                objectName: "word"
                width: parent.width
                horizontalAlignment: page.tall ? Text.AlignHCenter : Text.AlignLeft
                text: page.known || page.held ? Heading.word(page.heading) : ""
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: (page.tall ? 26 : 23) * page.u
                font.weight: Font.Light
            }
            Text {
                objectName: "status"
                width: parent.width
                topPadding: 8 * page.u
                horizontalAlignment: page.tall ? Text.AlignHCenter : Text.AlignLeft
                wrapMode: Text.Wrap
                text: page.status()
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * page.u
            }
        }
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "north",
                icon: "north",
                name: qsTr("True north"),
                on: page.app.trueNorth.value === true
            },
            {
                id: "hold",
                icon: "hold",
                name: qsTr("Hold"),
                on: page.held
            },
            {
                id: "calibrate",
                icon: "calibrate",
                name: qsTr("Calibrate")
            },
            {
                id: "level",
                icon: "angle",
                name: qsTr("Level")
            }
        ]
        onPicked: id => page.act(id)
    }
}
