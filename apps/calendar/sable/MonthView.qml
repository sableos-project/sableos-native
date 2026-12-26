pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Sailfish.Silica 1.0
import "../CalendarLogic.js" as Logic
import "Days.js" as Days
import "ui/Look.js" as Look

// A month: each day with a ring that fills with what it holds, and under the
// month the first of the chosen day's events.
Item {
    id: view

    required property var page
    readonly property real u: page.u
    readonly property var days: Days.monthDays(page.date, page.firstDay)
    readonly property real rowHeight: Math.min(40 * u, (height - 24 * u - 30 * u) / (days.length / 7))

    function move(across, down) {
        page.date = Days.plus(page.date, across + 7 * down);
    }

    function turn(by) {
        page.date = Days.plusMonths(page.date, by);
    }

    function enter() {
        page.view = "day";
    }

    Row {
        id: names

        x: 10 * view.u
        width: parent.width - 2 * x

        Repeater {
            model: 7

            Text {
                required property int index

                width: names.width / 7
                height: 24 * view.u
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: Qt.locale().standaloneDayName((view.page.firstDay + index) % 7, Locale.NarrowFormat)
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 13 * view.u
            }
        }
    }
    Grid {
        id: grid

        objectName: "monthDays"
        x: names.x
        anchors.top: names.bottom
        columns: 7

        Repeater {
            model: view.days

            MouseArea {
                id: cell

                required property date modelData
                readonly property bool inMonth: modelData.getMonth() === view.page.date.getMonth()
                readonly property bool today: Days.same(modelData, view.page.today)
                readonly property bool chosen: Days.same(modelData, view.page.date)
                readonly property var events: view.page.app.eventsOn(modelData)
                readonly property real part: inMonth ? Days.ring(events) : 0

                objectName: "day-" + Logic.dateKey(modelData)
                width: names.width / 7
                height: view.rowHeight
                onClicked: chosen ? view.enter() : view.page.date = modelData
                Accessible.role: Accessible.Button
                Accessible.name: Format.formatDate(modelData, Formatter.DateLong) + ", " + Days.countText(events.length)
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 1
                    color: cell.pressed ? Look.raised : "transparent"
                    border.width: cell.chosen ? 2 * view.u : 0
                    border.color: Look.accent
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 29 * view.u
                    height: width
                    radius: width / 2
                    color: cell.today ? Look.accent : "transparent"
                    border.width: cell.part > 0 && !cell.today ? 1.5 * view.u : 0
                    border.color: Look.line
                }
                Shape {
                    anchors.centerIn: parent
                    width: 29 * view.u
                    height: width
                    visible: cell.part > 0 && !cell.today
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        strokeColor: Look.accent
                        strokeWidth: 2 * view.u
                        fillColor: "transparent"

                        PathAngleArc {
                            centerX: 14.5 * view.u
                            centerY: centerX
                            radiusX: 13.5 * view.u
                            radiusY: radiusX
                            startAngle: -90
                            sweepAngle: 360 * cell.part
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    text: cell.modelData.getDate()
                    color: cell.today ? Look.black : cell.inMonth ? Look.ink : Look.faint
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * view.u
                    font.weight: cell.today ? Font.DemiBold : Font.Normal
                }
            }
        }
    }
    Column {
        id: below

        // As many of the day's events as there is room for.
        readonly property int room: Math.max(1, Math.floor((view.height - y) / (28 * view.u)))
        readonly property var events: view.page.dayEvents

        objectName: "monthBelow"
        anchors.top: grid.bottom
        width: parent.width

        Repeater {
            model: below.events.slice(0, below.room)

            MouseArea {
                id: line

                required property var modelData
                required property int index
                // Told by the last line.
                readonly property int more: index === below.room - 1 ? below.events.length - below.room : 0

                width: below.width
                height: 28 * view.u
                onClicked: view.page.app.openEvent(modelData)

                Text {
                    x: 20 * view.u
                    width: parent.width - x - rest.width - 28 * view.u
                    anchors.verticalCenter: parent.verticalCenter
                    text: view.page.app.timeText(line.modelData) + "   " + line.modelData.title
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: line.pressed ? Look.accent : Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * view.u
                }
                Text {
                    id: rest

                    anchors {
                        right: parent.right
                        rightMargin: 20 * view.u
                        verticalCenter: parent.verticalCenter
                    }
                    text: line.more > 0 ? qsTr("and %1 more").arg(line.more) : ""
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * view.u
                }
            }
        }
    }
}
