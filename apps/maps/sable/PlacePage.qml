import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../MapsLogic.js" as Logic
import "ui"

// A place: where it is, the way there, and its address to copy.
SablePage {
    id: page

    property var app
    // Kept while the page goes away, as the place may be cleared.
    property var place: ({
            name: "",
            address: "",
            type: "",
            lat: 0,
            lon: 0
        })
    readonly property string position: place.lat.toFixed(5) + ", " + place.lon.toFixed(5)

    function copy(text) {
        Clipboard.text = text;
        Notices.show(qsTr("Copied"));
    }

    objectName: "placePage"
    Component.onCompleted: if (app.selectedPlace)
        place = app.selectedPlace
    onStatusChanged: if (status === PageStatus.Active)
        rows.focusRow(0)

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.place.name
        note: Logic.placeKind(page.place.type)
    }
    RowList {
        id: rows

        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        u: page.u
        rows: [
            {
                id: "directions",
                icon: "north",
                title: page.app.router.routing ? qsTr("Finding a route") : qsTr("Directions"),
                busy: page.app.router.routing,
                act: () => page.app.requestDirections()
            },
            {
                id: "map",
                icon: "place",
                title: qsTr("Show on the map"),
                leaf: true,
                act: () => {
                    page.app.selectPlace(page.place);
                    page.pageStack.pop();
                }
            },
            {
                id: "address",
                icon: "copy",
                title: qsTr("Copy the address"),
                detail: page.place.address,
                note: true,
                leaf: true,
                act: () => page.copy(page.place.address)
            },
            {
                id: "position",
                icon: "copy",
                title: qsTr("Copy the position"),
                detail: page.position,
                leaf: true,
                act: () => page.copy(page.position)
            }
        ]
    }
}
