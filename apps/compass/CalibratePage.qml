import QtQuick
import Sailfish.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// How to teach the compass the phone's own magnets: a phone going round a
// figure 8. The shell learns from every turn; this page says when it has.
SablePage {
    id: page

    property var app
    readonly property bool tall: height > width
    property real t: 0

    objectName: "calibratePage"

    NumberAnimation on t {
        running: page.status === PageStatus.Active && Application.state === Qt.ApplicationActive
        from: 0
        to: 2 * Math.PI
        duration: 4000
        loops: Animation.Infinite
    }
    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Calibrate")
    }
    Grid {
        anchors.horizontalCenter: parent.horizontalCenter
        y: title.height + (page.height - title.height - height) / 2
        columns: page.tall ? 1 : 2
        spacing: 24 * page.u
        horizontalItemAlignment: Grid.AlignHCenter
        verticalItemAlignment: Grid.AlignVCenter

        Item {
            id: eight

            width: 150 * page.u
            height: 220 * page.u

            Canvas {
                anchors.fill: parent
                onPaint: {
                    const c = getContext("2d");
                    c.strokeStyle = Look.accent;
                    c.lineWidth = 3 * page.u;
                    c.setLineDash([2.4, 2.4]);
                    for (let i = 0; i <= 100; i++) {
                        const a = i / 100 * 2 * Math.PI;
                        c.lineTo(width / 2 + Math.sin(2 * a) * width * 0.38, height / 2 - Math.cos(a) * height * 0.42);
                    }
                    c.stroke();
                }
            }
            Rectangle {
                x: eight.width / 2 + Math.sin(2 * page.t) * eight.width * 0.38 - width / 2
                y: eight.height / 2 - Math.cos(page.t) * eight.height * 0.42 - height / 2
                width: 40 * page.u
                height: 50 * page.u
                radius: 5 * page.u
                rotation: Math.sin(2 * page.t) * 40
                color: Look.raised
                border.color: Look.ink
                border.width: 1.5 * page.u

                Rectangle {
                    x: 5 * page.u
                    y: 5 * page.u
                    width: parent.width - 2 * x
                    height: 24 * page.u
                    color: Look.accent
                }
            }
        }
        Column {
            width: (page.tall ? 330 : 190) * page.u
            spacing: 8 * page.u

            Text {
                objectName: "calibrateTitle"
                width: parent.width
                wrapMode: Text.Wrap
                text: page.app.calibrated ? qsTr("Calibrated") : qsTr("Move the phone in a figure 8")
                color: page.app.calibrated ? Look.accent : Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 22 * page.u
                font.weight: Font.Light
            }
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                text: page.app.calibrated ? qsTr("The compass knows this phone's own magnets. It learns again by itself if they change.") : qsTr("Do it a few times, turning it as you go. Keep away from metal, magnets and speakers.")
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 16 * page.u
            }
        }
    }
}
