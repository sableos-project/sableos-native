pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "../ClockLogic.js" as Logic
import "Typed.js" as Typed
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed

// The timer: type how long, as on a microwave, Enter starts it, Space or
// Enter pauses it and R clears it. Up and Down add and take off a minute. The
// letters type their digits, without Alt.
FocusScope {
    id: view

    property var page
    readonly property var app: page.app
    readonly property real u: page.u
    readonly property var countdown: app.countdown
    readonly property bool idle: !countdown.running && countdown.remaining === 0
    property string digits
    readonly property var lengths: [60, 180, 300, 600, 900, 1800, 3600]

    function enter() {
        forceActiveFocus();
    }

    function start(seconds) {
        if (seconds <= 0 || seconds >= 100 * 3600)
            return;
        countdown.reset();
        app.setTimer(seconds);
        countdown.start();
        digits = "";
    }

    function go() {
        if (countdown.running)
            countdown.pause();
        else if (countdown.remaining > 0)
            countdown.start();
        else
            start(digits === "" ? lastLength() : Typed.seconds(digits));
    }

    function lastLength() {
        return countdown.total;
    }

    function clear() {
        digits = "";
        countdown.reset();
    }

    // A minute more or less, of one that runs too.
    function change(seconds) {
        if (idle) {
            const next = Typed.seconds(digits) + seconds;
            digits = next <= 0 ? "" : Logic.pad2(Math.floor(next / 3600)) + Logic.pad2(Math.floor(next % 3600 / 60)) + Logic.pad2(next % 60);
            return;
        }
        const on = countdown.running;
        countdown.pause();
        const left = countdown.remaining + seconds;
        if (left > 0) {
            const total = Math.max(left, countdown.total + seconds);
            countdown.set(left);
            countdown.total = total;
        }
        if (on)
            countdown.start();
    }

    function menuItems() {
        return idle ? [] : [
            {
                icon: countdown.running ? "pause" : "play",
                name: countdown.running ? qsTr("Pause") : qsTr("Go on"),
                key: qsTr("Space"),
                act: go
            },
            {
                icon: "close",
                name: qsTr("Clear"),
                key: "R",
                act: clear
            }
        ];
    }

    function keyed(event) {
        const digit = idle ? Printed.digit(event.text) : "";
        if (digit !== "") {
            if (digits.length < 6 && (digits !== "" || digit !== "0"))
                digits += digit;
            return true;
        }
        switch (event.key) {
        case Qt.Key_Up:
            change(60);
            return true;
        case Qt.Key_Down:
            change(-60);
            return true;
        case Qt.Key_Backspace:
            if (!idle)
                return false;
            digits = digits.slice(0, -1);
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
        case Qt.Key_R:
            clear();
            return true;
        }
        return false;
    }

    Column {
        anchors.centerIn: parent
        width: parent.width
        spacing: 14 * view.u

        Text {
            objectName: "timerText"
            anchors.horizontalCenter: parent.horizontalCenter
            text: view.idle ? Typed.shown(view.digits) : Logic.formatCountdown(view.countdown.remaining)
            color: view.idle && view.digits === "" ? Look.muted : Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 62 * view.u
            font.weight: Font.Light
            font.features: ({
                    "tnum": 1
                })
        }
        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 300 * view.u
            height: 20 * view.u

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: !view.idle
                width: parent.width
                height: 3 * view.u
                color: Look.line

                Rectangle {
                    width: parent.width * (view.countdown.total > 0 ? Math.min(1, view.countdown.remaining / view.countdown.total) : 0)
                    height: parent.height
                    color: Look.accent
                }
            }
            Text {
                objectName: "timerHint"
                anchors.centerIn: parent
                visible: view.idle
                text: view.digits === "" ? qsTr("Type how long: 530 is 5 min 30 s") : Typed.lengthText(Typed.seconds(view.digits))
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * view.u
            }
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: view.idle

            Repeater {
                model: view.lengths

                MouseArea {
                    id: length

                    required property int modelData

                    objectName: "length"
                    width: 54 * view.u
                    height: 40 * view.u
                    onClicked: view.start(modelData)
                    Accessible.role: Accessible.Button
                    Accessible.name: Typed.lengthText(modelData)
                    Accessible.onPressAction: clicked(null)

                    Text {
                        anchors.centerIn: parent
                        text: Typed.lengthText(length.modelData)
                        color: length.pressed ? Look.ink : Look.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 15 * view.u
                    }
                }
            }
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 16 * view.u

            BigButton {
                objectName: "clearButton"
                u: view.u
                text: qsTr("Clear")
                enabled: !view.idle || view.digits !== ""
                onClicked: view.clear()
            }
            BigButton {
                objectName: "goButton"
                u: view.u
                main: true
                text: view.countdown.running ? qsTr("Pause") : view.idle ? qsTr("Start") : qsTr("Go on")
                enabled: !view.idle || view.digits !== ""
                onClicked: view.go()
            }
        }
    }
}
