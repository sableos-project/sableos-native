import QtQuick
import Sailfish.Silica 1.0
import "Heading.js" as Heading
import "sable/ui/Look.js" as Look

// BlackBerry's compass: a thick ring that stays level while the phone tilts
// under it. The dark body is a stack of discs, each a little further from
// the eye, so its side comes into view as it leans; the card and the needle
// turn on top of it, the needle standing off the card with a shadow.
Item {
    id: dial

    property real heading: 0
    property var up: ({
            x: 0,
            y: 0,
            z: 1
        })
    property color north: Look.accent
    readonly property var lean: Heading.lean(up)
    property real _turn: 0
    readonly property real thick: width * 0.11

    onHeadingChanged: _turn = Heading.near(_turn, heading)

    // A plane `depth` below the card, leaning with it.
    component Plane: Item {
        id: plane

        property real depth: 0
        readonly property real _out: Math.sin(dial.lean.angle * Math.PI / 180) * depth

        anchors.fill: parent
        transform: [
            Rotation {
                origin.x: plane.width / 2
                origin.y: plane.height / 2
                axis.x: dial.lean.y
                axis.y: dial.lean.x
                axis.z: 0
                angle: dial.lean.angle
            },
            Translate {
                x: -dial.lean.x * plane._out
                y: dial.lean.y * plane._out
            }
        ]
    }

    Repeater {
        model: 12

        Plane {
            required property int index
            readonly property real k: index / 11

            depth: dial.thick * (1 - k)

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Qt.rgba(0.07 + 0.13 * parent.k, 0.08 + 0.14 * parent.k, 0.09 + 0.16 * parent.k, 1)
            }
        }
    }
    Plane {
        // The rim, lit from the top.
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: "#8C96A0"
                }
                GradientStop {
                    position: 0.45
                    color: "#3A4148"
                }
                GradientStop {
                    position: 1
                    color: "#23282D"
                }
            }
        }
        Rectangle {
            anchors.fill: parent
            anchors.margins: parent.width * 0.022
            radius: width / 2
            color: "#0A0D10"
        }
    }
    Plane {
        // The card lies a little inside the rim.
        depth: dial.thick * 0.18

        Item {
            id: card

            anchors.fill: parent
            rotation: -dial._turn

            Behavior on rotation {
                NumberAnimation {
                    duration: 160
                    easing.type: Easing.OutQuad
                }
            }
            Canvas {
                anchors.fill: parent
                onPaint: {
                    const c = getContext("2d");
                    const r = width / 2;
                    c.reset();
                    c.translate(r, r);
                    for (let d = 0; d < 360; d += 5) {
                        const main = d % 30 === 0;
                        c.save();
                        c.rotate(d * Math.PI / 180);
                        c.strokeStyle = main ? "#FFFFFF" : "#8C8C8C";
                        c.lineWidth = main ? r * 0.014 : r * 0.008;
                        c.beginPath();
                        c.moveTo(0, -r * 0.92);
                        c.lineTo(0, -r * (main ? 0.81 : 0.86));
                        c.stroke();
                        c.restore();
                    }
                }
            }
            Repeater {
                model: ["N", "30", "60", "E", "120", "150", "S", "210", "240", "W", "300", "330"]

                Item {
                    id: mark

                    required property string modelData
                    required property int index
                    readonly property bool letter: index % 3 === 0

                    anchors.fill: parent
                    rotation: index * 30

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: parent.height * (mark.letter ? 0.175 : 0.15) - height / 2
                        text: mark.modelData
                        color: mark.index === 0 ? dial.north : mark.letter ? Look.ink : Look.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: dial.width * (mark.letter ? 0.115 : 0.05)
                        font.weight: mark.index === 0 ? Font.DemiBold : Font.Normal
                    }
                }
            }
            Needle {
                anchors.fill: parent
                anchors.margins: parent.width * 0.09
                anchors.verticalCenterOffset: parent.width * 0.02
                flat: true
            }
        }
    }
    Plane {
        depth: -dial.thick * 0.35

        Needle {
            anchors.fill: parent
            anchors.margins: parent.width * 0.09
            rotation: card.rotation
        }
    }
}
