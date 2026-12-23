import QtQuick
import Sailfish.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// The morning summary and rain alerts, which sabled sends.
SablePage {
    id: page

    property var app
    property bool ready: false
    property string morning // "07:00", "" for none
    property bool rain: false

    objectName: "alertsPage"
    Component.onCompleted: app.tools.ask("WeatherAlerts", "", [], (morning, rain) => {
        page.morning = morning;
        page.rain = rain;
        page.ready = true;
    })
    onStatusChanged: if (status === PageStatus.Active)
        first.forceActiveFocus()

    function save() {
        app.tools.ask("SetWeatherAlerts", "sb", [morning, rain], null, () => problem.visible = true);
    }

    function pickTime() {
        const now = (morning || "07:00").split(":").map(Number);
        const dialog = pageStack.push("Sailfish.Silica.TimePickerDialog", {
            hour: now[0],
            minute: now[1]
        });
        dialog.accepted.connect(() => {
            page.morning = String(dialog.hour).padStart(2, "0") + ":" + String(dialog.minute).padStart(2, "0");
            page.save();
        });
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Weather alerts")
    }
    Column {
        anchors.top: title.bottom
        width: parent.width
        enabled: page.ready
        opacity: enabled ? 1 : 0.5

        ToggleRow {
            id: first

            objectName: "morning"
            width: parent.width
            u: page.u
            title: qsTr("Morning summary")
            detail: qsTr("The day's weather as a notification")
            on: page.morning !== ""
            KeyNavigation.down: time.enabled ? time : wet
            onToggled: on => {
                page.morning = on ? "07:00" : "";
                page.save();
            }
        }
        ListRow {
            id: time

            objectName: "time"
            width: parent.width
            u: page.u
            enabled: page.morning !== ""
            opacity: enabled ? 1 : 0.4
            title: qsTr("At")
            trailing: page.morning === "" ? "" : new Date(2000, 0, 1, ...page.morning.split(":")).toLocaleTimeString(Qt.locale(), Qt.locale().timeFormat(Locale.ShortFormat))
            trailingColor: Look.accent
            KeyNavigation.up: first
            KeyNavigation.down: wet
            onClicked: page.pickTime()
        }
        ToggleRow {
            id: wet

            objectName: "rain"
            width: parent.width
            u: page.u
            title: qsTr("Rain alerts")
            detail: qsTr("When rain or snow starts within two hours")
            on: page.rain
            KeyNavigation.up: time.enabled ? time : first
            onToggled: on => {
                page.rain = on;
                page.save();
            }
        }
        Text {
            id: problem

            x: 16 * page.u
            width: parent.width - 2 * x
            topPadding: 10 * page.u
            visible: false
            wrapMode: Text.Wrap
            text: qsTr("That was not saved.")
            color: Look.alert
            font.family: Theme.fontFamily
            font.pixelSize: 15 * page.u
        }
    }
}
