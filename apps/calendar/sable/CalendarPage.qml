pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../CalendarLogic.js" as Logic
import "Days.js" as Days
import "ui"
import "ui/Look.js" as Look

// The calendar: a month, a week, a day or a list, on one chosen day. As on a
// BlackBerry M, W, D and A change the view, T is today, N a new event, S
// searches, the arrows go through the days and Space on to the next page.
SablePage {
    id: page

    property var app
    property string view: "month"
    property date date: new Date()
    property date today: new Date()
    readonly property int firstDay: Qt.locale().firstDayOfWeek
    readonly property var dayEvents: app.eventsOn(date)
    readonly property string titleText: {
        const month = Qt.locale().standaloneMonthName(date.getMonth());
        switch (view) {
        case "month":
        case "week":
            return month + " " + date.getFullYear();
        case "day":
            return Qt.locale().standaloneDayName(date.getDay(), Locale.LongFormat) + ", " + Days.dayText(date);
        default:
            return qsTr("Agenda");
        }
    }

    objectName: "calendarPage"
    steps: true

    function goToday() {
        today = new Date();
        date = today;
    }

    function search() {
        view = "agenda";
        shown.item.startSearch();
    }

    function eventMenu(event) {
        menu.show(event.title, [
            {
                icon: "calendar",
                name: qsTr("Open"),
                act: () => page.app.openEvent(event)
            },
            event.readOnly ? null : {
                icon: "edit",
                name: qsTr("Edit"),
                act: () => page.app.editEvent(event)
            }, event.readOnly ? null : {
                icon: "delete",
                name: qsTr("Delete"),
                act: () => page.app.deleteEvent(event.id)
            }]);
    }

    function mainMenu() {
        const to = (name, icon, text, key) => view === name ? null : {
                icon: icon,
                name: text,
                key: key,
                act: () => page.view = name
            };
        menu.show("", [
            {
                icon: "add",
                name: qsTr("New event"),
                key: "N",
                act: () => page.app.newEvent(page.date)
            },
            {
                icon: "today",
                name: qsTr("Today"),
                key: "T",
                act: page.goToday
            },
            to("month", "month", qsTr("Month"), "M"), to("week", "week", qsTr("Week"), "W"), to("day", "day", qsTr("Day"), "D"), to("agenda", "list", qsTr("Agenda"), "A"),
            {
                icon: "search",
                name: qsTr("Search"),
                key: "S",
                act: page.search
            },
            {
                icon: "place",
                name: qsTr("Go to a date"),
                key: "G",
                act: page.pickDate
            }
        ]);
    }

    function pickDate() {
        const dialog = pageStack.push("Sailfish.Silica.DatePickerDialog", {
            date: date
        });
        dialog.accepted.connect(() => page.date = dialog.date);
    }

    keyed: event => {
        const v = shown.item;
        switch (event.key) {
        case Qt.Key_Left:
            v.move(-1, 0);
            return true;
        case Qt.Key_Right:
            v.move(1, 0);
            return true;
        case Qt.Key_Up:
            v.move(0, -1);
            return true;
        case Qt.Key_Down:
            v.move(0, 1);
            return true;
        case Qt.Key_Space:
            v.turn(event.modifiers & Qt.ShiftModifier ? -1 : 1);
            return true;
        case Qt.Key_P:
            v.turn(-1);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            v.enter();
            return true;
        case Qt.Key_M:
            view = "month";
            return true;
        case Qt.Key_W:
            view = "week";
            return true;
        case Qt.Key_D:
            view = "day";
            return true;
        case Qt.Key_A:
            view = "agenda";
            return true;
        case Qt.Key_T:
            goToday();
            return true;
        case Qt.Key_N:
        case Qt.Key_C:
            app.newEvent(date);
            return true;
        case Qt.Key_S:
            search();
            return true;
        case Qt.Key_G:
            pickDate();
            return true;
        case Qt.Key_Menu:
            mainMenu();
            return true;
        }
        return false;
    }

    // Now moves on; past midnight today does too.
    Timer {
        interval: 60000
        repeat: true
        running: page.app.applicationActive
        triggeredOnStart: true
        onTriggered: page.today = new Date()
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.titleText
        icon: "today"
        iconName: qsTr("Today")
        icon2: "menu"
        icon2Name: qsTr("More")
        onIconClicked: page.goToday()
        onIcon2Clicked: page.mainMenu()
    }
    Loader {
        id: shown

        objectName: "calendarView"
        anchors {
            top: heading.bottom
            bottom: bar.top
        }
        width: parent.width
        sourceComponent: page.view === "month" ? month : page.view === "agenda" ? agenda : hours
    }
    Component {
        id: month

        MonthView {
            page: page
        }
    }
    Component {
        id: hours

        HoursView {
            page: page
            dayCount: page.view === "week" ? 7 : 1
        }
    }
    Component {
        id: agenda

        AgendaView {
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
                id: "month",
                icon: "month",
                name: qsTr("Month"),
                on: page.view === "month"
            },
            {
                id: "week",
                icon: "week",
                name: qsTr("Week"),
                on: page.view === "week"
            },
            {
                id: "new",
                icon: "add",
                name: qsTr("New event"),
                main: true
            },
            {
                id: "day",
                icon: "day",
                name: qsTr("Day"),
                on: page.view === "day"
            },
            {
                id: "agenda",
                icon: "list",
                name: qsTr("Agenda"),
                on: page.view === "agenda"
            }
        ]
        onPicked: id => {
            if (id === "new")
                page.app.newEvent(page.date);
            else
                page.view = id;
        }
    }
}
