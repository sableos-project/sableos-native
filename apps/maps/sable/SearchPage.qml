pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// Places by name, or the last ones while nothing is typed. A press shows the
// place on the map.
SablePage {
    id: page

    property var app
    property string query
    readonly property string asked: search.text.trim()
    readonly property bool recent: asked === ""
    readonly property bool failed: !recent && app.searchError !== ""

    function choose(place) {
        app.selectPlace(place);
        pageStack.pop();
    }

    function ask() {
        pause.stop();
        app.search(asked);
    }

    objectName: "searchPage"
    Component.onCompleted: {
        search.text = query;
        // One asked for from outside, not a letter typed on the map.
        if (asked.length > 1)
            ask();
        else
            app.search("");
    }
    onStatusChanged: if (status === PageStatus.Active && !view.activeFocus)
        search.start("")
    onAskedChanged: {
        pause.stop();
        if (asked.length > 2)
            pause.restart();
        else
            app.search("");
    }
    keyed: event => {
        if (!/^\S$/.test(event.text) || event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))
            return false;
        search.start(event.text);
        return true;
    }

    Timer {
        id: pause

        interval: 500
        onTriggered: page.ask()
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Search places")
        note: page.app.searching ? qsTr("Searching") : ""
        icon: page.failed && !page.app.searching ? "refresh" : ""
        iconName: qsTr("Try again")
        onIconClicked: page.ask()
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        height: 42 * u
        u: page.u
        prompt: qsTr("Address, place or postcode")
        // Enter searches at once; the results take it from there.
        onEntered: {
            if (page.app.lastQuery !== page.asked)
                page.ask();
            else if (view.count > 0)
                view.forceActiveFocus();
        }
        onClosed: page.pageStack.pop()
    }
    SilicaListView {
        id: view

        objectName: "resultsView"
        anchors {
            top: search.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.recent ? page.app.recentPlaces : page.app.searchResults
        delegate: ListRow {
            required property var modelData

            u: page.u
            icon: page.recent ? "history" : "place"
            title: modelData.name
            detail: modelData.address
            onClicked: page.choose(modelData)
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        anchors.centerIn: view
        visible: view.count === 0 && !page.app.searching && !pause.running
        u: page.u
        title: page.failed ? qsTr("Search didn't work") : page.recent || page.app.lastQuery === "" ? qsTr("Find a place") : qsTr("No places found")
        text: page.failed ? page.app.searchError : page.recent || page.app.lastQuery === "" ? qsTr("The places you choose are kept here.") : qsTr("Check the spelling, or try a street, city or postcode.")
    }
}
