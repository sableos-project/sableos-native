pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../MapsLogic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// The way, turn by turn: by car, on foot or by bicycle until it starts.
SablePage {
    id: page

    property var app
    readonly property bool active: app.routingMode === "active"
    readonly property var route: app.currentRoute
    readonly property var modes: ["auto", "pedestrian", "bicycle"]

    function toMap() {
        pageStack.pop();
    }

    function pick(id) {
        if (id === "go" && !app.router.routing)
            app.startNavigation();
        else if (id === "map")
            toMap();
        else if (id === "end")
            app.endNavigation();
    }

    objectName: "routePage"
    // Ending the route leaves nothing to show.
    onRouteChanged: if (!route && status === PageStatus.Active)
        toMap()
    onStatusChanged: if (status === PageStatus.Active)
        view.forceActiveFocus()
    keyed: event => {
        if (event.isAutoRepeat || event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))
            return false;
        const letter = event.text.toUpperCase();
        if (letter === "G" && !active)
            pick("go");
        else if (letter === "M")
            pick("map");
        else if (letter === (active ? "E" : "C"))
            pick("end");
        else if (!active && ["1", "2", "3"].includes(letter))
            app.setMode(modes[Number(letter) - 1]);
        else
            return false;
        return true;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.app.selectedPlace ? page.app.selectedPlace.name : qsTr("Route")
        note: page.app.router.routing ? qsTr("Finding a route") : !page.route ? "" : Logic.formatDuration(page.active ? page.app.remainingRoute.time : page.route.duration) + " · " + Logic.formatDistance(page.active ? page.app.remainingRoute.distance : page.route.distance)
    }
    TabRow {
        id: tabs

        anchors.top: title.bottom
        width: parent.width
        height: visible ? 36 * u : 0
        visible: !page.active
        u: page.u
        names: [
            {
                id: "auto",
                name: qsTr("Drive")
            },
            {
                id: "pedestrian",
                name: qsTr("Walk")
            },
            {
                id: "bicycle",
                name: qsTr("Cycle")
            }
        ]
        current: page.app.currentMode
        onPicked: id => page.app.setMode(id)
    }
    SilicaListView {
        id: view

        objectName: "maneuverView"
        anchors {
            top: tabs.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        model: page.app.maneuvers
        opacity: page.app.router.routing ? 0.5 : 1
        delegate: ListRow {
            id: row

            required property var modelData
            required property int index
            readonly property bool next: page.active && index === page.app.currentManeuverIndex + 1

            u: page.u
            wraps: true
            contentHeight: fits
            lead: 56
            title: modelData.length > 0 ? Logic.formatDistance(modelData.length * 1000) : qsTr("Arrive")
            titleColor: next ? Look.accent : Look.ink
            detail: modelData.instruction
            detailColor: next ? Look.ink : Look.muted
            opacity: page.active && index <= page.app.currentManeuverIndex ? 0.5 : 1

            Icon {
                x: 14 * row.u
                y: (row.contentHeight - height) / 2
                width: 28 * row.u
                height: width
                sourceSize: Qt.size(width, width)
                source: Logic.maneuverIcon(row.modelData.type)
                color: row.next ? Look.accent : Look.ink
            }
        }

        VerticalScrollDecorator {}
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: (page.active ? [] : [
                {
                    id: "go",
                    icon: "north",
                    name: qsTr("Start"),
                    off: page.app.router.routing
                }
            ]).concat([
            {
                id: "map",
                icon: "place",
                name: qsTr("Map")
            },
            {
                id: "end",
                icon: "close",
                name: page.active ? qsTr("End") : qsTr("Clear")
            }
        ])
        onPicked: id => page.pick(id)
    }
}
