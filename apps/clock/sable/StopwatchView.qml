pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "../ClockLogic.js" as Logic
import "ui/Look.js" as Look

// The stopwatch: Space or Enter starts and stops it, L marks a lap, R sets
// it back.
FocusScope {
    id: view

    property var page
    readonly property real u: page.u
    readonly property var watch: page.app.stopwatch
    readonly property var splits: Logic.lapSplits(watch.laps)

    function enter() {
        forceActiveFocus();
    }

    function go() {
        if (watch.running)
            watch.stop();
        else
            watch.start();
    }

    function lap() {
        if (watch.running)
            watch.lap();
    }

    function menuItems() {
        return [watch.running ? {
                icon: "flag",
                name: qsTr("Lap"),
                key: "L",
                act: lap
            } : null, watch.elapsed > 0 ? {
                icon: "repeat",
                name: qsTr("Back to zero"),
                key: "R",
                act: () => view.watch.reset()
            } : null];
    }

    function keyed(event) {
        switch (event.key) {
        case Qt.Key_Down:
            laps.contentY = Math.min(Math.max(0, laps.contentHeight - laps.height), laps.contentY + 36 * u);
            return true;
        case Qt.Key_Up:
            laps.contentY = Math.max(0, laps.contentY - 36 * u);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
        case Qt.Key_Space:
            go();
            return true;
        case Qt.Key_L:
            lap();
            return true;
        case Qt.Key_R:
        case Qt.Key_Backspace:
            watch.reset();
            return true;
        }
        return false;
    }

    Text {
        id: time

        objectName: "stopwatchText"
        anchors.horizontalCenter: parent.horizontalCenter
        y: (view.watch.laps.length > 0 ? 12 : 70) * view.u
        text: Logic.formatStopwatch(view.watch.elapsed)
        color: Look.ink
        font.family: Theme.fontFamily
        font.pixelSize: 62 * view.u
        font.weight: Font.Light
        font.features: ({
                "tnum": 1
            })
    }
    Row {
        id: buttons

        anchors {
            top: time.bottom
            topMargin: 8 * view.u
            horizontalCenter: parent.horizontalCenter
        }
        spacing: 16 * view.u

        BigButton {
            objectName: "lapButton"
            u: view.u
            text: view.watch.running ? qsTr("Lap") : qsTr("Reset")
            enabled: view.watch.running || view.watch.elapsed > 0
            onClicked: view.watch.running ? view.watch.lap() : view.watch.reset()
        }
        BigButton {
            objectName: "goButton"
            u: view.u
            main: true
            text: view.watch.running ? qsTr("Stop") : view.watch.elapsed > 0 ? qsTr("Go on") : qsTr("Start")
            onClicked: view.go()
        }
    }
    ListView {
        id: laps

        objectName: "lapList"
        anchors {
            top: buttons.bottom
            topMargin: 14 * view.u
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: view.splits.length

        delegate: Item {
            id: lapRow

            required property int index
            // The last one first.
            readonly property int number: view.splits.length - 1 - index

            width: laps.width
            height: 36 * view.u

            Rectangle {
                width: parent.width
                height: 1
                color: Look.line
            }
            Text {
                x: 16 * view.u
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Lap %1").arg(lapRow.number + 1)
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * view.u
            }
            Text {
                anchors.centerIn: parent
                text: Logic.formatStopwatch(view.splits[lapRow.number] || 0)
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * view.u
                font.features: ({
                        "tnum": 1
                    })
            }
            Text {
                anchors {
                    right: parent.right
                    rightMargin: 16 * view.u
                    verticalCenter: parent.verticalCenter
                }
                text: Logic.formatStopwatch(view.watch.laps[lapRow.number] || 0)
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * view.u
                font.features: ({
                        "tnum": 1
                    })
            }
        }
    }
}
