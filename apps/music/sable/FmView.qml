import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look
import "Media.js" as Media

// The FM page: the frequency, the dial, and the station with what it plays.
Item {
    id: view

    property real u: 1
    property var center
    readonly property var radio: center.radio
    // The station the dial is on, playing or not; null between stations.
    readonly property var station: center.onAir ? radio.station : (center.fmStations.find(s => Media.khz(s) === radio.frequency) || null)
    readonly property bool plugged: radio.headset || radio.onFm
    property real clock: Date.now()

    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: view.center.recording && view.visible
        onTriggered: view.clock = Date.now()
    }

    Column {
        width: parent.width

        Text {
            id: number

            objectName: "bigFrequency"
            anchors.horizontalCenter: parent.horizontalCenter
            text: Media.mhz(dial.shown)
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 54 * view.u
            font.weight: Font.Light
            height: 58 * view.u
            verticalAlignment: Text.AlignVCenter
            Accessible.ignored: true

            Text {
                anchors {
                    left: parent.right
                    leftMargin: 6 * view.u
                    baseline: parent.baseline
                }
                text: qsTr("MHz")
                color: Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 13 * view.u
            }
        }
        FmDial {
            id: dial

            objectName: "dial"
            width: parent.width
            u: view.u
            frequency: view.radio.frequency || 98000
            stations: view.center.fmStations
            onTuned: khz => view.center.tune(khz)
        }
    }

    // Under the dial: the station, or what FM needs before it can play.
    Item {
        anchors {
            top: parent.top
            topMargin: 106 * view.u
            left: parent.left
            leftMargin: 14 * view.u
            right: parent.right
            rightMargin: 8 * view.u
            bottom: parent.bottom
        }

        Column {
            width: parent.width - star.width

            Row {
                spacing: 8 * view.u

                KindMark {
                    anchors.verticalCenter: parent.verticalCenter
                    u: view.u
                    kind: "fm"
                }
                Text {
                    objectName: "fmStatus"
                    anchors.verticalCenter: parent.verticalCenter
                    text: view.center.recording ? qsTr("Recording %1").arg(Media.duration((view.clock - view.radio.recordingSince) / 1000)) : view.radio.scanning ? qsTr("Looking for stations…") : !view.plugged ? qsTr("Headphones needed") : view.radio.onFm ? Media.joined([qsTr("Live"), view.station ? view.center.stationDetail(view.station) : ""]) : qsTr("Off")
                    color: view.center.recording ? Look.alert : Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 13 * view.u
                    textFormat: Text.PlainText
                }
            }
            Text {
                objectName: "stationName"
                width: parent.width
                text: view.station ? view.center.stationName(view.station) : view.radio.onFm ? qsTr("No station name") : view.center.fmStations.length === 0 ? qsTr("Scan to find stations") : qsTr("FM radio")
                elide: Text.ElideRight
                textFormat: Text.PlainText
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 23 * view.u
                font.weight: Font.Bold
            }
            Text {
                objectName: "onAirNow"
                width: parent.width
                text: !view.plugged ? qsTr("Plug in wired headphones: FM uses their cable as its aerial. It never plays over the internet.") : view.radio.onFm ? Media.joined([view.radio.title, view.radio.artist]) : ""
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 15 * view.u
            }
        }

        MouseArea {
            id: star

            objectName: "fmStar"
            anchors.right: parent.right
            width: 46 * view.u
            height: width
            visible: view.station !== null
            onClicked: view.center.star("station", view.station)
            Accessible.role: Accessible.CheckBox
            Accessible.name: qsTr("Favourite")
            Accessible.checked: visible && view.center.isStarred("station", view.station)
            Accessible.onPressAction: clicked(null)

            MediaIcon {
                anchors.centerIn: parent
                name: "favourite"
                size: 30 * view.u
                filled: star.visible && view.center.isStarred("station", view.station)
                color: filled ? Look.accent : Look.muted
            }
        }
    }
}
