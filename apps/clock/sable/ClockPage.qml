pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// Alarms, a timer, a stopwatch and the time elsewhere. A, T, S and W or Left
// and Right change between them; N is a new alarm or another city.
SablePage {
    id: page

    property var app
    property string view: "alarms"
    readonly property var views: ["alarms", "timer", "stopwatch", "world"]
    readonly property alias item: shown.item

    objectName: "clockPage"
    steps: true

    function show(name) {
        view = name;
        shown.item.enter();
    }

    function add() {
        if (view === "world")
            pageStack.push(Qt.resolvedUrl("CityPage.qml"), {
                app: app
            });
        else
            app.editAlarm(null);
    }

    function mainMenu() {
        const to = (name, icon, text, key) => view === name ? null : {
                icon: icon,
                name: text,
                key: key,
                act: () => page.show(name)
            };
        menu.show("", [view === "alarms" || view === "world" ? {
                icon: "add",
                name: view === "world" ? qsTr("Add a city") : qsTr("New alarm"),
                key: "N",
                act: page.add
            } : null].concat(shown.item.menuItems ? shown.item.menuItems() : [], [to("alarms", "alarm", qsTr("Alarms"), "A"), to("timer", "hourglass", qsTr("Timer"), "T"), to("stopwatch", "stopwatch", qsTr("Stopwatch"), "S"), to("world", "world", qsTr("World"), "W")]));
    }

    keyed: event => {
        if (shown.item.keyed(event))
            return true;
        const n = views.length;
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            show(views[(views.indexOf(view) + (event.key === Qt.Key_Left ? n - 1 : 1)) % n]);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_A:
            show("alarms");
            return true;
        case Qt.Key_T:
            show("timer");
            return true;
        case Qt.Key_S:
            show("stopwatch");
            return true;
        case Qt.Key_W:
            show("world");
            return true;
        case Qt.Key_N:
        case Qt.Key_C:
            if (view !== "world" && view !== "alarms")
                return false;
            add();
            return true;
        case Qt.Key_Menu:
            mainMenu();
            return true;
        }
        return false;
    }
    onStatusChanged: if (status === PageStatus.Active)
        shown.item.enter()

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.view === "alarms" ? qsTr("Clock") : page.view === "timer" ? qsTr("Timer") : page.view === "stopwatch" ? qsTr("Stopwatch") : qsTr("World clock")
        icon: page.view === "alarms" || page.view === "world" ? "add" : ""
        iconName: page.view === "world" ? qsTr("Add a city") : qsTr("New alarm")
        icon2: "menu"
        icon2Name: qsTr("More")
        onIconClicked: page.add()
        onIcon2Clicked: page.mainMenu()
    }
    Loader {
        id: shown

        objectName: "clockView"
        anchors {
            top: heading.bottom
            bottom: bar.top
        }
        width: parent.width
        sourceComponent: page.view === "alarms" ? alarms : page.view === "timer" ? timer : page.view === "stopwatch" ? stopwatch : world
    }
    Component {
        id: alarms

        AlarmsView {
            page: page
        }
    }
    Component {
        id: timer

        TimerView {
            page: page
        }
    }
    Component {
        id: stopwatch

        StopwatchView {
            page: page
        }
    }
    Component {
        id: world

        WorldView {
            page: page
        }
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "alarms",
                icon: "alarm",
                name: qsTr("Alarms"),
                on: page.view === "alarms"
            },
            {
                id: "timer",
                icon: "hourglass",
                name: qsTr("Timer"),
                on: page.view === "timer"
            },
            {
                id: "stopwatch",
                icon: "stopwatch",
                name: qsTr("Stopwatch"),
                on: page.view === "stopwatch"
            },
            {
                id: "world",
                icon: "world",
                name: qsTr("World"),
                on: page.view === "world"
            }
        ]
        onPicked: id => page.show(id)
    }
}
