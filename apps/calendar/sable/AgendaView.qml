pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../CalendarLogic.js" as Logic
import "Days.js" as Days
import "ui"

// What comes, day by day, from the chosen day on; or what a search finds.
Item {
    id: view

    required property var page
    readonly property real u: page.u
    readonly property string query: search.text.trim()
    readonly property var entries: query === "" ? Days.agenda(page.app.events, page.date, 90) : Logic.search(page.app.events, query).map(e => ({
                day: e.date,
                event: e
            }))

    function move(across, down) {
        if (across !== 0)
            page.date = Days.plus(page.date, across);
        else if (list.count > 0 && !list.activeFocus)
            enterList();
    }

    function turn(by) {
        page.date = Days.plus(page.date, 7 * by);
    }

    function enter() {
        enterList();
    }

    function startSearch() {
        search.start("");
    }

    function enterList() {
        if (list.count === 0)
            return;
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    function dayText(key) {
        const day = Logic.parseDate(key);
        const name = Days.same(day, page.today) ? qsTr("Today") : Days.same(day, Days.plus(page.today, 1)) ? qsTr("Tomorrow") : Qt.locale().standaloneDayName(day.getDay(), Locale.LongFormat);
        return name + ", " + Days.dayText(day);
    }

    SearchBar {
        id: search

        width: parent.width
        u: view.u
        prompt: qsTr("Search the calendar")
        onEntered: view.enterList()
        onClosed: view.page.forceActiveFocus()
    }
    SilicaListView {
        id: list

        objectName: "agendaList"
        anchors {
            top: search.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: view.entries
        // Each day's first event has the day over it.
        delegate: FocusScope {
            id: entry

            required property var modelData
            required property int index
            readonly property bool first: index === 0 || view.entries[index - 1]?.day !== modelData.day

            objectName: "agendaRow"
            width: list.width
            height: day.height + row.height

            ListHeading {
                id: day

                width: parent.width
                height: entry.first ? 26 * view.u : 0
                visible: entry.first
                u: view.u
                text: view.dayText(entry.modelData.day)
            }
            ListRow {
                id: row

                y: day.height
                focus: true
                u: view.u
                contentHeight: 52 * view.u
                title: entry.modelData.event.title
                detail: [view.page.app.timeRangeText(entry.modelData.event), entry.modelData.event.location].filter(t => t).join(", ")
                onClicked: view.page.app.openEvent(entry.modelData.event)
                onMenuRequested: view.page.eventMenu(entry.modelData.event)
            }
        }
    }
    EmptyNote {
        u: view.u
        visible: list.count === 0
        title: view.query === "" ? qsTr("Nothing planned") : qsTr("Nothing found")
        text: view.query === "" ? qsTr("Press N for a new event") : qsTr("Search looks at titles, places and notes")
    }
}
