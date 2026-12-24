pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Weather.js" as Weather
import "sable/ui"
import "sable/ui/Look.js" as Look

// Now, the next hours and the days ahead; the second view is hour by hour.
// Left and Right change view, R refreshes, P is for places.
SablePage {
    id: page

    property var app
    property bool hourly: false
    readonly property var forecast: app.forecast
    readonly property var current: forecast ? forecast.current : null
    readonly property int offset: forecast ? forecast.timezone_offset : 0
    readonly property var today: forecast && forecast.daily.length > 0 ? forecast.daily[0] : null
    readonly property var dayNames: [qsTr("Sunday"), qsTr("Monday"), qsTr("Tuesday"), qsTr("Wednesday"), qsTr("Thursday"), qsTr("Friday"), qsTr("Saturday")]

    objectName: "todayPage"
    steps: true

    function act(id) {
        switch (id) {
        case "today":
        case "hourly":
            hourly = id === "hourly";
            break;
        case "places":
            pageStack.push(Qt.resolvedUrl("PlacesPage.qml"), {
                app: app
            });
            break;
        case "alerts":
            pageStack.push(Qt.resolvedUrl("AlertsPage.qml"), {
                app: app
            });
            break;
        case "refresh":
            app.refresh();
            break;
        case "menu":
            menu.show("", [
                {
                    icon: "calibrate",
                    name: qsTr("Refresh"),
                    act: () => act("refresh")
                },
                {
                    icon: "bell",
                    name: qsTr("Morning summary and rain alerts"),
                    act: () => act("alerts")
                }
            ]);
        }
    }

    function note() {
        if (app.status === "updating" || app.status === "locating")
            return qsTr("Updating");
        if (app.status === "offline")
            return qsTr("Offline");
        if (!forecast || !forecast.updated)
            return "";
        return qsTr("Updated %1").arg(Qt.formatTime(new Date(forecast.updated * 1000), Qt.locale().timeFormat(Locale.ShortFormat)));
    }

    function detail() {
        const c = current;
        const lines = [];
        if (!c)
            return "";
        if (c.wind_speed !== null)
            lines.push(qsTr("Wind %1 %2").arg(Weather.speed(c.wind_speed, app.milesPerHour)).arg(c.wind_direction === null ? "" : Weather.compass(c.wind_direction)));
        if (c.humidity !== null)
            lines.push(qsTr("humidity %1%").arg(c.humidity));
        if (c.uv_index)
            lines.push(qsTr("UV %1").arg(Weather.uvLevel(c.uv_index).toLowerCase()));
        return lines.join(", ");
    }

    keyed: event => {
        const id = {
            [Qt.Key_Left]: hourly ? "today" : "hourly",
            [Qt.Key_Right]: hourly ? "today" : "hourly",
            [Qt.Key_H]: "hourly",
            [Qt.Key_T]: "today",
            [Qt.Key_P]: "places",
            [Qt.Key_A]: "alerts",
            [Qt.Key_R]: "refresh",
            [Qt.Key_Menu]: "menu"
        }[event.key];
        if (id) {
            act(id);
            return true;
        }
        const view = hourly ? hours : days;
        const step = 88 * u;
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Space:
            view.contentY = Math.min(Math.max(0, view.contentHeight - view.height), view.contentY + step);
            return true;
        case Qt.Key_Up:
            view.contentY = Math.max(0, view.contentY - step);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.forecast ? page.forecast.location.name : qsTr("Weather")
        note: page.note()
    }
    EmptyNote {
        u: page.u
        visible: !page.forecast
        title: page.app.status === "no-location" ? qsTr("Where are you?") : page.app.status === "offline" ? qsTr("You are offline") : qsTr("Getting the forecast")
        text: page.app.status === "no-location" ? qsTr("The phone could not find its place. Press P to choose one.") : ""
    }
    Item {
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        visible: page.forecast !== null

        Flickable {
            id: days

            objectName: "days"
            anchors.fill: parent
            visible: !page.hourly
            clip: true
            contentHeight: whole.height
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: whole

                width: parent.width

                Item {
                    width: parent.width
                    height: 124 * page.u

                    Column {
                        x: 16 * page.u
                        y: 2 * page.u
                        width: parent.width - 130 * page.u

                        Text {
                            objectName: "temperature"
                            text: page.current ? page.app.degrees(page.current.temperature) : ""
                            color: Look.ink
                            font.family: Theme.fontFamily
                            font.pixelSize: 56 * page.u
                            font.weight: Font.ExtraLight
                            lineHeight: 0.95
                        }
                        Text {
                            objectName: "condition"
                            width: parent.width
                            elide: Text.ElideRight
                            text: page.current ? Weather.condition(page.current.symbol) : ""
                            color: Look.ink
                            font.family: Theme.fontFamily
                            font.pixelSize: 18 * page.u
                            font.weight: Font.Light
                        }
                        Text {
                            objectName: "feels"
                            width: parent.width
                            elide: Text.ElideRight
                            text: page.current && page.today ? qsTr("Feels like %1. High %2, low %3.").arg(page.app.degrees(page.current.apparent)).arg(page.app.degrees(page.today.high)).arg(page.app.degrees(page.today.low)) : ""
                            color: Look.muted
                            font.family: Theme.fontFamily
                            font.pixelSize: 14 * page.u
                        }
                    }
                    SableIcon {
                        anchors.right: parent.right
                        anchors.rightMargin: 18 * page.u
                        y: 14 * page.u
                        name: page.forecast ? Weather.glyph(page.forecast.current.symbol, page.forecast.hourly.length === 0 || page.forecast.hourly[0].is_day) : ""
                        size: 84 * page.u
                        color: Look.accent
                    }
                }
                Text {
                    objectName: "outlook"
                    x: 16 * page.u
                    width: parent.width - 2 * x
                    height: 26 * page.u
                    elide: Text.ElideRight
                    text: page.forecast ? Weather.outlook(page.forecast.hourly, page.app.now, page.offset, page.app.twelveHour) : ""
                    color: Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * page.u
                }
                Rectangle {
                    width: parent.width
                    height: 74 * page.u
                    color: Look.heading

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Look.line
                    }
                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 8 * page.u
                        anchors.rightMargin: 8 * page.u

                        Repeater {
                            model: page.forecast ? Weather.upcoming(page.forecast.hourly, page.app.now, 6, 1) : []

                            Column {
                                id: hour

                                required property var modelData

                                objectName: "hour"
                                width: (page.width - 16 * page.u) / 6
                                topPadding: 6 * page.u
                                spacing: 2 * page.u

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: Weather.hour(hour.modelData.time, page.offset, page.app.twelveHour)
                                    color: Look.muted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 13 * page.u
                                }
                                SableIcon {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    name: Weather.glyph(hour.modelData.symbol, hour.modelData.is_day)
                                    size: 22 * page.u
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: page.app.degrees(hour.modelData.temperature)
                                    color: Look.ink
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 15 * page.u
                                }
                            }
                        }
                    }
                }
                Repeater {
                    model: page.forecast ? page.forecast.daily : []

                    Rectangle {
                        id: day

                        required property var modelData
                        required property int index

                        objectName: "day"
                        width: whole.width
                        height: 42 * page.u
                        color: Look.black

                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Look.line
                        }
                        Text {
                            x: 16 * page.u
                            anchors.verticalCenter: parent.verticalCenter
                            text: day.index === 0 ? qsTr("Today") : Weather.weekday(day.modelData.date, page.dayNames)
                            color: Look.ink
                            font.family: Theme.fontFamily
                            font.pixelSize: 16 * page.u
                        }
                        Row {
                            anchors.right: parent.right
                            anchors.rightMargin: 16 * page.u
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 14 * page.u

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: day.modelData.precipitation_probability >= 10
                                text: day.modelData.precipitation_probability + "%"
                                color: Look.accent
                                font.family: Theme.fontFamily
                                font.pixelSize: 13 * page.u
                            }
                            SableIcon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: Weather.glyph(day.modelData.symbol, true)
                                size: 24 * page.u
                            }
                            Repeater {
                                model: [day.modelData.high, day.modelData.low]

                                Text {
                                    required property var modelData
                                    required property int index

                                    width: 34 * page.u
                                    horizontalAlignment: Text.AlignRight
                                    text: page.app.degrees(modelData)
                                    color: index === 0 ? Look.ink : Look.muted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 16 * page.u
                                }
                            }
                        }
                    }
                }
                Text {
                    objectName: "more"
                    x: 16 * page.u
                    width: parent.width - 2 * x
                    topPadding: 8 * page.u
                    bottomPadding: 10 * page.u
                    wrapMode: Text.Wrap
                    text: page.forecast ? qsTr("%1. Sunrise %2, sunset %3. Forecast by %4.").arg(page.detail()).arg(Weather.clock(page.today ? page.today.sunrise : 0, page.offset, page.app.twelveHour)).arg(Weather.clock(page.today ? page.today.sunset : 0, page.offset, page.app.twelveHour)).arg(page.forecast.attribution) : ""
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 13 * page.u
                }
            }
        }
        ListView {
            id: hours

            objectName: "hours"
            anchors.fill: parent
            visible: page.hourly
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.forecast ? Weather.upcoming(page.forecast.hourly, page.app.now, 48, 1) : []
            delegate: Rectangle {
                id: line

                required property var modelData

                width: hours.width
                height: 42 * page.u
                color: Look.black

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Look.line
                }
                Text {
                    x: 16 * page.u
                    width: 66 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    text: Weather.hour(line.modelData.time, page.offset, page.app.twelveHour)
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * page.u
                }
                SableIcon {
                    x: 82 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    name: Weather.glyph(line.modelData.symbol, line.modelData.is_day)
                    size: 24 * page.u
                }
                Text {
                    x: 116 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    text: page.app.degrees(line.modelData.temperature)
                    color: Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 17 * page.u
                }
                Text {
                    x: 160 * page.u
                    width: parent.width - x - 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                    text: [line.modelData.precipitation > 0 ? qsTr("%1 mm").arg(line.modelData.precipitation) : "", Weather.speed(line.modelData.wind_speed, page.app.milesPerHour) + " " + (line.modelData.wind_direction === null ? "" : Weather.compass(line.modelData.wind_direction))].filter(t => t !== "").join("   ")
                    color: line.modelData.precipitation > 0 ? Look.accent : Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * page.u
                }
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
                id: "today",
                icon: "today",
                name: qsTr("Today"),
                on: !page.hourly
            },
            {
                id: "hourly",
                icon: "hourly",
                name: qsTr("Hourly"),
                on: page.hourly
            },
            {
                id: "places",
                icon: "place",
                name: qsTr("Places")
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => page.act(id)
    }
}
