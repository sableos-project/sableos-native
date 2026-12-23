pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../ClockLogic.js" as Logic
import "ui"

// Another city for the world clock: type its name or its country.
SablePage {
    id: page

    property var app

    objectName: "cityPage"
    onStatusChanged: if (status === PageStatus.Active)
        searchBar.start("")

    function toRow(index) {
        list.forceLayout();
        if (index < 0 || list.count === 0)
            return searchBar.start("");
        list.currentIndex = Math.min(index, list.count - 1);
        list.currentItem.forceActiveFocus();
    }

    function add(city) {
        app.addCity(city);
        pageStack.pop();
    }

    keyed: event => {
        const on = list.currentItem && list.currentItem.activeFocus;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(on ? list.currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            toRow(on ? list.currentIndex - 1 : 0);
            return true;
        }
        if (on && /^[^\x00-\x20\x7f]$/.test(event.text)) {
            searchBar.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("Add a city")
    }
    SearchBar {
        id: searchBar

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("City or country")
        // Enter with a name typed takes the first.
        onEntered: page.toRow(0)
        onClosed: pageStack.pop()
    }
    SilicaListView {
        id: list

        objectName: "cities"
        anchors {
            top: searchBar.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: Logic.filterCities(Logic.knownCities, searchBar.text)

        delegate: ListRow {
            required property var modelData
            required property int index

            objectName: "city"
            width: list.width
            u: page.u
            title: modelData.name
            detail: modelData.country || ""
            onClicked: page.add(modelData)
            onActiveFocusChanged: if (activeFocus)
                list.currentIndex = index
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: qsTr("No such city")
        text: qsTr("Try its country, or a larger one nearby.")
    }
}
