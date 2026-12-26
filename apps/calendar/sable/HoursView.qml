pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "../CalendarLogic.js" as Logic
import "Days.js" as Days
import "ui/Look.js" as Look

// A day, or a week with a column a day, by the hour. Up and Down go through
// the chosen day's events, Left and Right through the days.
Item {
    id: view

    required property var page
    property int dayCount: 1
    readonly property real u: page.u
    readonly property date first: dayCount === 7 ? Days.weekStart(page.date, page.firstDay) : page.date
    readonly property var days: Array.from({
        length: dayCount
    }, (_, i) => Days.plus(first, i))
    readonly property real hourHeight: (dayCount === 1 ? 46 : 36) * u
    readonly property real gutter: 40 * u
    readonly property real columnWidth: (width - gutter) / dayCount
    // The event picked with the keys, among the day's.
    property int picked: -1
    readonly property var pickedEvent: picked >= 0 && picked < page.dayEvents.length ? page.dayEvents[picked] : null
    readonly property string dateKey: Logic.dateKey(page.date)
    readonly property int allDayRows: days.reduce((most, day) => Math.max(most, page.app.eventsOn(day).filter(e => e.allDay).length), 0)

    onDateKeyChanged: picked = -1

    function move(across, down) {
        if (across !== 0) {
            page.date = Days.plus(page.date, across);
            return;
        }
        const count = page.dayEvents.length;
        if (count > 0 && (picked + down >= 0 || picked < 0) && picked + down < count) {
            picked = picked < 0 ? (down > 0 ? 0 : count - 1) : picked + down;
            const block = Days.blocks([page.dayEvents[picked]], dateKey)[0];
            if (block)
                show(block.from, block.to);
        } else {
            hours.contentY = Math.max(0, Math.min(hours.contentHeight - hours.height, hours.contentY + down * 2 * hourHeight));
        }
    }

    function turn(by) {
        page.date = Days.plus(page.date, by * dayCount);
    }

    function enter() {
        if (pickedEvent)
            page.app.openEvent(pickedEvent);
        else if (dayCount === 7)
            page.view = "day";
        else
            page.app.newEvent(page.date);
    }

    function show(from, to) {
        const top = from / 60 * hourHeight, bottom = to / 60 * hourHeight;
        if (top < hours.contentY + 6 * u)
            hours.contentY = Math.max(0, top - 6 * u);
        else if (bottom > hours.contentY + hours.height)
            hours.contentY = Math.min(hours.contentHeight - hours.height, bottom - hours.height + 6 * u);
    }

    Component.onCompleted: {
        // From an hour before now, or the first of the day's events.
        const now = new Date();
        const blocks = Days.blocks(page.dayEvents, dateKey);
        const from = blocks.length > 0 ? Math.min(blocks[0].from, 10 * 60) : Days.same(page.date, now) ? now.getHours() * 60 - 60 : 8 * 60;
        hours.contentY = Math.max(0, Math.min(hours.contentHeight - hours.height, from / 60 * hourHeight - 6 * u));
    }

    // The week's days, the chosen one in the accent colour.
    Row {
        id: names

        x: view.gutter
        height: visible ? 38 * view.u : 0
        visible: view.dayCount > 1

        Repeater {
            model: view.dayCount > 1 ? view.days : []

            MouseArea {
                id: day

                required property date modelData
                readonly property bool chosen: Days.same(modelData, view.page.date)
                readonly property bool today: Days.same(modelData, view.page.today)

                objectName: "weekday-" + Logic.dateKey(modelData)
                width: view.columnWidth
                height: names.height
                onClicked: chosen ? view.page.view = "day" : view.page.date = modelData
                Accessible.role: Accessible.Button
                Accessible.name: Format.formatDate(modelData, Formatter.DateLong)

                Rectangle {
                    anchors.fill: parent
                    color: Look.raised
                    visible: day.chosen
                }
                Column {
                    anchors.centerIn: parent

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: Qt.locale().standaloneDayName(day.modelData.getDay(), Locale.ShortFormat)
                        color: day.chosen ? Look.accent : Look.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: 12 * view.u
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: day.modelData.getDate()
                        color: day.today || day.chosen ? Look.accent : Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 16 * view.u
                        font.weight: day.today ? Font.DemiBold : Font.Normal
                    }
                }
            }
        }
    }

    component EventBlock: Rectangle {
        id: block

        required property var event
        readonly property bool lit: view.pickedEvent !== null && view.pickedEvent.id === event.id

        objectName: "event-" + event.id
        color: press.pressed ? Look.accent : lit ? Look.accentDeepLit : Look.accentDeep
        border.width: lit ? 2 * view.u : 0
        border.color: Look.ink
        clip: true

        Rectangle {
            width: 3 * view.u
            height: parent.height
            color: block.event.readOnly ? Look.muted : Look.accent
        }
        Column {
            x: (view.dayCount > 1 ? 5 : 9) * view.u
            y: 2 * view.u
            width: parent.width - x - 2 * view.u

            Text {
                width: parent.width
                text: block.event.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                wrapMode: view.dayCount > 1 ? Text.WrapAnywhere : Text.NoWrap
                maximumLineCount: view.dayCount > 1 ? Math.max(1, Math.floor((block.height - 4 * view.u) / (14 * view.u))) : 1
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: (view.dayCount > 1 ? 11 : 15) * view.u
            }
            Text {
                width: parent.width
                visible: view.dayCount === 1 && !block.event.allDay && block.height > 36 * view.u
                text: [view.page.app.timeRangeText(block.event), block.event.location].filter(t => t).join(", ")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 13 * view.u
            }
        }
        MouseArea {
            id: press

            anchors.fill: parent
            onClicked: view.page.app.openEvent(block.event)
            Accessible.role: Accessible.Button
            Accessible.name: block.event.title + ", " + view.page.app.timeRangeText(block.event)
            Accessible.onPressAction: clicked(null)
        }
    }

    // What lasts all day, over the hours.
    Item {
        id: allDay

        anchors.top: names.bottom
        width: parent.width
        height: Math.min(3, view.allDayRows) * 22 * view.u + (view.allDayRows > 0 ? 4 * view.u : 0)
        clip: true

        Repeater {
            model: Days.flat(view.days, (day, column) => view.page.app.eventsOn(day).filter(e => e.allDay).map((event, row) => ({
                            event: event,
                            column: column,
                            row: row
                        })))

            EventBlock {
                required property var modelData

                event: modelData.event
                x: view.gutter + modelData.column * view.columnWidth + 1
                y: 2 * view.u + modelData.row * 22 * view.u
                width: view.columnWidth - 2
                height: 20 * view.u
            }
        }
    }
    Rectangle {
        id: line

        anchors.top: allDay.bottom
        width: parent.width
        height: 1
        color: Look.line
    }
    Flickable {
        id: hours

        objectName: "hours"
        anchors {
            top: line.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: 24 * view.hourHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Repeater {
            model: 24

            Item {
                id: hour

                required property int index

                y: index * view.hourHeight
                width: hours.width
                height: view.hourHeight

                Rectangle {
                    x: view.gutter
                    width: parent.width - x
                    height: 1
                    color: Look.line
                }
                Text {
                    width: view.gutter - 6 * view.u
                    y: -height / 2
                    horizontalAlignment: Text.AlignRight
                    visible: hour.index > 0
                    text: Qt.locale().timeFormat(Locale.ShortFormat).includes("AP") || Qt.locale().timeFormat(Locale.ShortFormat).includes("Ap") ? (hour.index % 12 || 12) + (hour.index < 12 ? "a" : "p") : hour.index
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 12 * view.u
                }
            }
        }
        MouseArea {
            objectName: "emptyHours"
            x: view.gutter
            width: parent.width - x
            height: hours.contentHeight
            onClicked: mouse => {
                const day = view.days[Math.min(view.dayCount - 1, Math.floor(mouse.x / view.columnWidth))];
                if (!Days.same(day, view.page.date))
                    view.page.date = day;
                else
                    view.page.app.newEventAt(day, Math.floor(mouse.y / view.hourHeight));
            }
        }
        Repeater {
            model: view.dayCount > 1 ? view.dayCount : 0

            Rectangle {
                required property int index

                x: view.gutter + index * view.columnWidth
                width: 1
                height: hours.contentHeight
                color: Look.line
            }
        }
        Repeater {
            model: Days.flat(view.days, (day, column) => Days.blocks(view.page.app.eventsOn(day), Logic.dateKey(day)).map(b => Object.assign({
                        column: column
                    }, b)))

            EventBlock {
                required property var modelData

                event: modelData.event
                x: view.gutter + (modelData.column + modelData.lane / modelData.lanes) * view.columnWidth + 1
                y: modelData.from / 60 * view.hourHeight + 1
                width: view.columnWidth / modelData.lanes - 2
                height: Math.max(18 * view.u, (modelData.to - modelData.from) / 60 * view.hourHeight - 2)
            }
        }
        // Now.
        Rectangle {
            readonly property int column: view.days.findIndex(d => Days.same(d, view.page.today))

            objectName: "nowLine"
            x: view.gutter + Math.max(0, column) * view.columnWidth
            y: (view.page.today.getHours() + view.page.today.getMinutes() / 60) * view.hourHeight
            width: view.columnWidth
            height: 2 * view.u
            color: Look.alert
            visible: column >= 0
        }
    }
}
