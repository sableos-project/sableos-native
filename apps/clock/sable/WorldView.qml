pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../ClockLogic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// The time here and in the cities chosen. D takes one away; U and J, or Up
// and Down with Shift, move it.
FocusScope {
    id: view

    property var page
    readonly property var app: page.app
    readonly property real u: page.u
    property date now: new Date()

    function enter() {
        toRow(list.currentIndex);
    }

    function toRow(index) {
        list.forceLayout();
        list.currentIndex = Math.max(0, Math.min(index, list.count - 1));
        (list.currentItem || view).forceActiveFocus();
    }

    function move(by) {
        const to = list.currentIndex + by;
        if (to < 0 || to >= list.count)
            return;
        app.moveCity(list.currentIndex, to);
        toRow(to);
    }

    function remove(city) {
        const at = list.currentIndex;
        remorse.execute(qsTr("Removing %1").arg(city.name), () => {
            view.app.removeCity(city.name);
            view.toRow(at);
        });
    }

    function cityMenu(city) {
        page.menu.show(city.name, [list.currentIndex > 0 ? {
                icon: "up",
                name: qsTr("Move up"),
                key: "U",
                act: () => view.move(-1)
            } : null, list.currentIndex < list.count - 1 ? {
                icon: "down",
                name: qsTr("Move down"),
                key: "J",
                act: () => view.move(1)
            } : null,
            {
                icon: "delete",
                name: qsTr("Remove"),
                key: "D",
                act: () => view.remove(city)
            }
        ]);
    }

    function keyed(event) {
        const city = list.currentItem && list.currentItem.activeFocus ? app.cities[list.currentIndex] : null;
        const shift = event.modifiers & Qt.ShiftModifier;
        switch (event.key) {
        case Qt.Key_Down:
            if (shift && city)
                move(1);
            else
                toRow(city ? list.currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            if (shift && city)
                move(-1);
            else
                toRow(list.currentIndex - 1);
            return true;
        }
        if (!city)
            return false;
        switch (event.key) {
        case Qt.Key_U:
            move(-1);
            return true;
        case Qt.Key_J:
            move(1);
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            if (!event.isAutoRepeat)
                remove(city);
            return true;
        case Qt.Key_Menu:
            cityMenu(city);
            return true;
        }
        return false;
    }

    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: view.app.applicationActive
        onTriggered: view.now = new Date()
    }
    RemorsePopup {
        id: remorse
    }
    SilicaListView {
        id: list

        objectName: "cityList"
        anchors.fill: parent
        clip: true
        model: view.app.cities
        header: Rectangle {
            width: list.width
            height: 74 * view.u
            color: Look.heading

            Text {
                id: here

                x: 16 * view.u
                anchors.verticalCenter: parent.verticalCenter
                text: Format.formatDate(view.now, Formatter.TimeValue)
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 42 * view.u
                font.weight: Font.Light
            }
            Column {
                anchors {
                    right: parent.right
                    rightMargin: 16 * view.u
                    verticalCenter: parent.verticalCenter
                }

                Text {
                    objectName: "here"
                    anchors.right: parent.right
                    text: Logic.zoneCity(view.app.localZone)
                    color: Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 15 * view.u
                }
                Text {
                    anchors.right: parent.right
                    text: Format.formatDate(view.now, Formatter.DateLong)
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * view.u
                }
            }
        }

        delegate: ListRow {
            id: item

            required property var modelData
            required property int index
            readonly property var info: view.app.cityTime(modelData, view.now)

            objectName: "cityRow"
            width: list.width
            u: view.u
            title: modelData.name
            detail: [info.diff, info.weekday].filter(t => t !== "").join(", ")
            tail: 130
            onClicked: view.cityMenu(modelData)
            onMenuRequested: {
                forceActiveFocus();
                view.cityMenu(modelData);
            }
            onActiveFocusChanged: if (activeFocus)
                list.currentIndex = index

            Text {
                anchors {
                    right: parent.right
                    rightMargin: 16 * view.u
                }
                y: (item.contentHeight - height) / 2
                text: item.info.time
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 25 * view.u
                font.weight: Font.Light
            }
        }

        VerticalScrollDecorator {}
    }
}
