pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look
import "Media.js" as Media

// The FM band as a tape that runs under a fixed needle. A drag moves it and
// tunes when let go; a tap tunes what was tapped. Known stations stand out.
Item {
    id: dial

    property real u: 1
    property int frequency: 98000
    property var stations: []

    signal tuned(int khz)

    // One step, 0.1 MHz, in px.
    readonly property real step: 8 * u
    // What the needle is on, in kHz, also while dragging or sliding there.
    property real shown: frequency
    readonly property int _first: Media.LOWEST / 100

    onFrequencyChanged: if (!drag.pressed)
        shown = frequency

    height: 44 * u
    clip: true
    Accessible.role: Accessible.Slider
    Accessible.name: qsTr("FM %1").arg(Media.mhz(frequency))
    Accessible.onIncreaseAction: tuned(Media.clamp(frequency + 100))
    Accessible.onDecreaseAction: tuned(Media.clamp(frequency - 100))

    Behavior on shown {
        enabled: !drag.pressed
        NumberAnimation {
            duration: 250
            easing.type: Easing.OutCubic
        }
    }

    Item {
        id: tape

        x: dial.width / 2 - (dial.shown / 100 - dial._first) * dial.step
        height: parent.height

        Repeater {
            model: (Media.HIGHEST - Media.LOWEST) / 100 + 1

            Item {
                id: tick

                required property int index
                readonly property int tenths: dial._first + index
                readonly property bool whole: tenths % 10 === 0

                x: index * dial.step

                Rectangle {
                    x: -width / 2
                    y: 6 * dial.u
                    width: Math.max(1, Math.round(dial.u * (tick.whole ? 1.2 : 0.8)))
                    height: (tick.whole ? 18 : tick.tenths % 5 === 0 ? 13 : 9) * dial.u
                    color: tick.whole ? Look.ink : Look.muted
                }
                Text {
                    visible: tick.whole
                    x: -width / 2
                    y: 27 * dial.u
                    text: tick.tenths / 10
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 12 * dial.u
                }
            }
        }
        Repeater {
            model: dial.stations

            Rectangle {
                required property var modelData

                x: (Media.khz(modelData) / 100 - dial._first) * dial.step - width / 2
                width: 5 * dial.u
                height: width
                radius: width / 2
                y: 0
                color: Look.accent
            }
        }
    }

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        width: 3 * dial.u
        height: 27 * dial.u
        color: Look.accent
    }

    MouseArea {
        id: drag

        property real _from
        property real _startX
        property bool _moved

        anchors.fill: parent
        preventStealing: true
        onPressed: mouse => {
            _from = dial.shown;
            _startX = mouse.x;
            _moved = false;
        }
        onPositionChanged: mouse => {
            if (!_moved && Math.abs(mouse.x - _startX) < dial.step)
                return;
            _moved = true;
            dial.shown = Math.max(Media.LOWEST, Math.min(Media.HIGHEST, _from - (mouse.x - _startX) / dial.step * 100));
        }
        onReleased: mouse => {
            const to = Media.clamp(_moved ? dial.shown : dial.shown + (mouse.x - dial.width / 2) / dial.step * 100);
            dial.shown = to;
            dial.tuned(to);
        }
        onCanceled: dial.shown = dial.frequency
    }
}
