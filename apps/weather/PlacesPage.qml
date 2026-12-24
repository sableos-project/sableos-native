pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// Where the weather is for: the phone's own place, or one the owner keeps.
// Typing looks for another; D takes one off the list.
SablePage {
    id: page

    property var app
    property var found: []
    property bool searching: false
    property string problem
    property int _asked: 0
    readonly property bool typed: search.text.trim().length > 1
    readonly property var here: app.forecast ? app.forecast.location : null
    readonly property var rows: typed ? found : [
        {
            automatic: true,
            name: qsTr("Where I am"),
            region: here && here.automatic ? here.name : ""
        }
    ].concat(app.places)

    objectName: "placesPage"
    steps: true

    function look() {
        const text = search.text.trim();
        if (!typed)
            return;
        const asked = ++_asked;
        searching = true;
        problem = "";
        app.search(text, list => {
            if (asked !== page._asked)
                return;
            page.searching = false;
            page.found = list;
        }, () => {
            if (asked !== page._asked)
                return;
            page.searching = false;
            page.found = [];
            page.problem = qsTr("The search did not work. Are you online?");
        });
    }

    function pick(row) {
        if (row.automatic)
            app.follow();
        else
            app.choose(row);
        pageStack.pop();
    }

    function shown(row) {
        if (!here)
            return false;
        return row.automatic ? here.automatic : !here.automatic && app.same(row, here);
    }

    function enterList() {
        if (list.count === 0)
            return;
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    keyed: event => {
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        if (event.key === Qt.Key_Down && !list.activeFocus) {
            enterList();
            return true;
        }
        if (row && !row.automatic && !typed && (event.key === Qt.Key_D || event.key === Qt.Key_Backspace)) {
            app.forget(row);
            return true;
        }
        if (!event.isAutoRepeat && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    // A search is one question to a shared, free service.
    Timer {
        id: pause

        interval: 700
        onTriggered: page.look()
    }
    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Places")
        icon: "search"
        iconName: qsTr("Search")
        onIconClicked: search.start("")
    }
    SearchBar {
        id: search

        objectName: "searchBar"
        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Town or city")
        onTextChanged: {
            page.found = [];
            pause.restart();
        }
        onEntered: page.enterList()
        onClosed: page.forceActiveFocus()
    }
    Item {
        anchors {
            top: search.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true

        ListView {
            id: list

            objectName: "places"
            anchors.fill: parent
            model: page.rows
            currentIndex: -1
            boundsBehavior: Flickable.StopAtBounds
            delegate: ListRow {
                required property var modelData

                objectName: "placeRow"
                width: list.width
                u: page.u
                title: modelData.name
                detail: modelData.region || ""
                trailing: page.shown(modelData) ? qsTr("Shown") : ""
                trailingColor: Look.accent
                onClicked: page.pick(modelData)
                onMenuRequested: if (!modelData.automatic && !page.typed)
                    page.menu.show(modelData.name, [
                        {
                            icon: "delete",
                            name: qsTr("Take off the list"),
                            act: () => page.app.forget(modelData)
                        }
                    ])
            }
        }
        EmptyNote {
            u: page.u
            visible: list.count === 0
            title: page.searching || pause.running ? qsTr("Searching") : page.problem !== "" ? page.problem : qsTr("No such place found")
        }
    }
}
