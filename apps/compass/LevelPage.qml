import QtQuick
import Sailfish.Silica 1.0
import "Level.js" as Level
import "sable/ui"
import "sable/ui/Look.js" as Look

// A spirit level: lying, a bubble in a ring; on an edge, a line that stays
// with the horizon. H holds the reading, Z makes this way of lying zero.
SablePage {
    id: page

    property var app
    readonly property bool tall: height > width
    property bool held: false
    property var kept: null
    readonly property var up: held && kept ? kept : app.up
    readonly property bool flat: Level.flat(up)
    // What counts as level, by how it lies.
    property var zero: ({
            x: 0,
            y: 0,
            turn: 0
        })
    readonly property real across: Level.slope(up).x - zero.x
    readonly property real along: Level.slope(up).y - zero.y
    readonly property real turned: Level.turn(up) - zero.turn
    readonly property real off: flat ? Math.sqrt(across * across + along * along) : Math.abs(turned)
    readonly property bool level: off < 0.5
    readonly property bool zeroed: zero.x !== 0 || zero.y !== 0 || zero.turn !== 0
    // The bubble follows a hand's shaking less.
    property real bubbleX: flat ? Math.max(-1, Math.min(1, across / 15)) : 0
    property real bubbleY: flat ? Math.max(-1, Math.min(1, -along / 15)) : 0

    objectName: "levelPage"

    function act(id) {
        if (id === "hold") {
            kept = app.up;
            held = !held;
        } else if (id === "zero") {
            const slope = Level.slope(up);
            zero = zeroed ? {
                x: 0,
                y: 0,
                turn: 0
            } : flat ? {
                x: slope.x,
                y: slope.y,
                turn: 0
            } : {
                x: 0,
                y: 0,
                turn: Level.turn(up)
            };
        }
    }

    Behavior on bubbleX {
        NumberAnimation {
            duration: 120
        }
    }
    Behavior on bubbleY {
        NumberAnimation {
            duration: 120
        }
    }

    keyed: event => {
        const id = {
            [Qt.Key_H]: "hold",
            [Qt.Key_Space]: "hold",
            [Qt.Key_Z]: "zero"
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
        title: qsTr("Level")
    }
    Grid {
        anchors.horizontalCenter: parent.horizontalCenter
        y: title.height + (bar.y - title.height - height) / 2
        columns: page.tall ? 1 : 2
        spacing: (page.tall ? 34 : 24) * page.u
        horizontalItemAlignment: Grid.AlignHCenter
        verticalItemAlignment: Grid.AlignVCenter

        Rectangle {
            id: ring

            objectName: "ring"
            width: (page.tall ? 300 : 210) * page.u
            height: width
            radius: width / 2
            color: Look.raised
            border.width: Math.max(1, 1.5 * page.u)
            border.color: page.level ? Look.accent : Look.outline
            clip: true

            // Lying.
            Rectangle {
                anchors.centerIn: parent
                visible: page.flat
                width: 64 * page.u
                height: width
                radius: width / 2
                color: "transparent"
                border.width: Math.max(1, 1.5 * page.u)
                border.color: Look.muted
            }
            Rectangle {
                objectName: "bubble"
                visible: page.flat
                width: 54 * page.u
                height: width
                radius: width / 2
                color: page.level ? Look.accent : Look.ink
                x: (ring.width - width) / 2 * (1 + page.bubbleX)
                y: (ring.height - height) / 2 * (1 + page.bubbleY)
            }
            // On an edge.
            Rectangle {
                anchors.centerIn: parent
                visible: !page.flat
                width: parent.width - 24 * page.u
                height: Math.max(1, page.u)
                color: Look.muted
            }
            Rectangle {
                objectName: "horizon"
                anchors.centerIn: parent
                visible: !page.flat
                width: parent.width - 24 * page.u
                height: 5 * page.u
                radius: height / 2
                antialiasing: true
                color: page.level ? Look.accent : Look.ink
                rotation: -page.turned
            }
        }
        Column {
            width: (page.tall ? 340 : 150) * page.u

            Text {
                objectName: "off"
                width: parent.width
                horizontalAlignment: page.tall ? Text.AlignHCenter : Text.AlignLeft
                text: Level.shown(page.off)
                color: page.level ? Look.accent : Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: (page.tall ? 84 : 56) * page.u
                font.weight: Font.ExtraLight
            }
            Text {
                objectName: "both"
                width: parent.width
                horizontalAlignment: page.tall ? Text.AlignHCenter : Text.AlignLeft
                wrapMode: Text.Wrap
                text: !page.app.allowed ? qsTr("Level needs the motion sensors. Allow it in Settings, under this app.") : page.level ? qsTr("Level") : page.flat ? qsTr("%1 across, %2 along").arg(Level.shown(page.across)).arg(Level.shown(page.along)) : qsTr("On its edge")
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * page.u
            }
            Text {
                width: parent.width
                topPadding: 8 * page.u
                horizontalAlignment: page.tall ? Text.AlignHCenter : Text.AlignLeft
                wrapMode: Text.Wrap
                text: page.held ? qsTr("Held. Press H to go on.") : page.zeroed ? qsTr("From the zero you set. Press Z for true level.") : ""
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
                id: "hold",
                icon: "hold",
                name: qsTr("Hold"),
                on: page.held
            },
            {
                id: "zero",
                icon: "calibrate",
                name: qsTr("Set zero"),
                on: page.zeroed
            }
        ]
        onPicked: id => page.act(id)
    }
}
