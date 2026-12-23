pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../ClockLogic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// The alarms, by their time of day. Enter opens one, Space turns it on or
// off, D deletes it.
FocusScope {
    id: view

    property var page
    readonly property var app: page.app
    readonly property var alarms: app.alarms.slice().sort((a, b) => a.time < b.time ? -1 : a.time > b.time ? 1 : a.id < b.id ? -1 : 1)
    property date now: new Date()
    readonly property var next: Logic.nextAlarm(alarms, now)

    function enter() {
        toRow(list.currentIndex);
    }

    function toRow(index) {
        list.forceLayout();
        list.currentIndex = Math.max(0, Math.min(index, list.count - 1));
        (list.currentItem || view).forceActiveFocus();
    }

    function toggle(alarm) {
        const at = list.currentIndex;
        app.toggleAlarm(alarm.id);
        toRow(at);
    }

    function remove(alarm) {
        const at = list.currentIndex;
        remorse.execute(qsTr("Deleting alarm"), () => {
            view.app.deleteAlarm(alarm.id);
            view.toRow(at);
        });
    }

    function alarmMenu(alarm) {
        page.menu.show(timeText(alarm), [
            {
                icon: "edit",
                name: qsTr("Edit"),
                act: () => view.app.editAlarm(alarm)
            },
            {
                icon: alarm.enabled ? "unticked" : "ticked",
                name: alarm.enabled ? qsTr("Turn off") : qsTr("Turn on"),
                key: qsTr("Space"),
                act: () => view.toggle(alarm)
            },
            {
                icon: "delete",
                name: qsTr("Delete"),
                key: "D",
                act: () => view.remove(alarm)
            }
        ]);
    }

    function timeText(alarm) {
        const t = Logic.parseTime(alarm.time);
        return Format.formatDate(new Date(2000, 0, 1, t.hour, t.minute), Formatter.TimeValue);
    }

    function detail(alarm) {
        const days = Logic.repeatSummary(alarm.repeat || [], d => Qt.locale().dayName(d, Locale.ShortFormat));
        const named = alarm.label && alarm.label !== "Alarm" && alarm.label !== qsTr("Alarm") ? alarm.label : "";
        return [named, days || (alarm.enabled ? qsTr("Once") : "")].filter(t => t !== "").join(", ") || qsTr("Off");
    }

    function keyed(event) {
        const alarm = list.currentItem && list.currentItem.activeFocus ? alarms[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(alarm ? list.currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            toRow(list.currentIndex - 1);
            return true;
        }
        if (!alarm || event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_D:
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            remove(alarm);
            return true;
        case Qt.Key_E:
            app.editAlarm(alarm);
            return true;
        case Qt.Key_Menu:
            alarmMenu(alarm);
            return true;
        }
        return false;
    }

    Timer {
        interval: 30000
        repeat: true
        triggeredOnStart: true
        running: view.app.applicationActive
        onTriggered: view.now = new Date()
    }
    RemorsePopup {
        id: remorse
    }
    Rectangle {
        id: soon

        width: parent.width
        height: visible ? 28 * view.page.u : 0
        visible: view.next !== null
        color: Look.heading

        Text {
            objectName: "nextAlarm"
            x: 16 * view.page.u
            anchors.verticalCenter: parent.verticalCenter
            text: view.next ? Logic.alarmIn(view.next.when, view.now) : ""
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * view.page.u
            font.weight: Font.DemiBold
        }
    }
    SilicaListView {
        id: list

        objectName: "alarmList"
        anchors {
            top: soon.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: view.alarms

        delegate: ToggleRow {
            id: item

            required property var modelData
            required property int index

            objectName: "alarmRow"
            width: list.width
            contentHeight: 58 * u
            u: view.page.u
            titleSize: 25
            titleColor: on ? Look.ink : Look.muted
            title: view.timeText(modelData)
            detail: view.detail(modelData)
            on: modelData.enabled === true
            opens: true
            onOpened: view.app.editAlarm(modelData)
            onToggled: {
                list.currentIndex = index;
                view.toggle(modelData);
            }
            onMenuRequested: {
                forceActiveFocus();
                view.alarmMenu(modelData);
            }
            onActiveFocusChanged: if (activeFocus)
                list.currentIndex = index
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: view.page.u
        visible: list.count === 0
        title: qsTr("No alarms")
        text: qsTr("Press N to set one.")
    }
}
