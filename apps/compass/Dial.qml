import QtQuick
import Sailfish.Silica 1.0
import "Heading.js" as Heading
import "sable/ui/Look.js" as Look

// BlackBerry's compass: a thick ring seen from the front at a slant, which
// leans as the phone does. The dark body is a stack of discs, each a little
// further from the eye, so its side shows; the card and the needle turn on
// top of it, the needle standing off the card with a shadow.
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
    // The lean on its way there: the phone says ten times a second.
    property real leanX: lean.x
    property real leanY: lean.y
    property real angle: lean.angle
    property real _turn: 0
    readonly property real thick: width * 0.075

    onHeadingChanged: _turn = Heading.near(_turn, heading)

    Behavior on leanX {
        Settle {}
    }
    Behavior on leanY {
        Settle {}
    }
    Behavior on angle {
        Settle {}
    }

    component Settle: NumberAnimation {
        duration: 140
    }

    // A plane `depth` below the card, leaning with it.
    component Plane: Item {
        id: plane

        property real depth: 0
        readonly property real _out: Math.sin(dial.angle * Math.PI / 180) * depth

        anchors.fill: parent
        transform: [
            Rotation {
                origin.x: plane.width / 2
                origin.y: plane.height / 2
                axis.x: dial.leanY
                axis.y: dial.leanX
                axis.z: 0
                angle: dial.angle
            },
            Translate {
                x: -dial.leanX * plane._out
                y: dial.leanY * plane._out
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
                id: side

                anchors.fill: parent
                radius: width / 2
                // Turned metal: light from the left, a groove near the top
                // and the foot.
                readonly property real k: parent.k > 0.72 && parent.k < 0.8 ? 0.1 : parent.k < 0.1 ? 0.55 : 0.35 + 0.65 * parent.k
                gradient: Gradient {
                    orientation: Gradient.Horizontal

                    GradientStop {
                        position: 0
                        color: Qt.rgba(0.16 * side.k, 0.18 * side.k, 0.2 * side.k, 1)
                    }
                    GradientStop {
                        position: 0.28
                        color: Qt.rgba(0.58 * side.k, 0.63 * side.k, 0.68 * side.k, 1)
                    }
                    GradientStop {
                        position: 0.6
                        color: Qt.rgba(0.24 * side.k, 0.27 * side.k, 0.3 * side.k, 1)
                    }
                    GradientStop {
                        position: 1
                        color: Qt.rgba(0.1 * side.k, 0.11 * side.k, 0.13 * side.k, 1)
                    }
                }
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
        depth: dial.thick * 0.14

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
        depth: -dial.thick * 0.6

        Needle {
            anchors.fill: parent
            anchors.margins: parent.width * 0.09
            rotation: card.rotation
        }
    }
}
