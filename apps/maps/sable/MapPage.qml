pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "../MapsLogic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// The map, with what is asked of it over its top, what was found over its
// bottom, and the actions of the moment in the bar. With nothing chosen a
// letter starts a search; else letters are the actions' keys. The arrows
// and the trackpad move the map.
SablePage {
    id: page

    property var app

    readonly property string mode: app.routingMode
    readonly property var place: app.selectedPlace
    readonly property string scene: app.awaitingStartPoint ? "start" : mode === "active" ? (app.arrived ? "arrived" : "driving") : mode === "preview" ? "route" : place ? "place" : "map"
    // The bar's; Enter does the first one.
    readonly property var acts: {
        const here = action("here", "locate", qsTr("My place"), "L", () => app.locateMe());
        const steps = action("steps", "list", qsTr("Steps"), "S", () => openRoute());
        switch (scene) {
        case "start":
            return [action("cancel", "close", qsTr("Cancel"), "C", () => app.awaitingStartPoint = false)];
        case "arrived":
            return [action("done", "check", qsTr("Done"), "E", () => app.endNavigation())];
        case "driving":
            return [steps, app.voice && app.voice.available ? action("voice", app.voice.muted ? "mute" : "speaker", app.voice.muted ? qsTr("Voice off") : qsTr("Voice on"), "V", () => app.voice.muted = !app.voice.muted) : null, here, action("end", "close", qsTr("End"), "E", () => app.endNavigation())].filter(a => a);
        case "route":
            return [action("go", "north", qsTr("Start"), "G", () => app.startNavigation()), steps, action("clear", "close", qsTr("Clear"), "C", () => app.endNavigation())];
        case "place":
            return [Object.assign(action("directions", "north", app.router.routing ? qsTr("Finding") : qsTr("Directions"), "D", () => app.requestDirections()), {
                    off: app.router.routing
                }), action("details", "info", qsTr("Details"), "I", () => openPlace()), here, action("clear", "close", qsTr("Clear"), "C", () => app.clearPlace())];
        }
        return [action("search", "search", qsTr("Search"), "", () => app.openSearch()), here, action("closer", "add", qsTr("Closer"), "", () => zoom(1)), action("farther", "minus", qsTr("Farther"), "", () => zoom(-1))];
    }

    function action(id, icon, name, key, act) {
        return {
            id: id,
            icon: icon,
            name: name,
            key: key,
            act: act
        };
    }

    function pick(id) {
        const found = acts.find(a => a.id === id);
        if (found && !found.off)
            found.act();
    }

    function zoom(by) {
        app.mapCall("zoomBy", by);
    }

    function openRoute() {
        pageStack.push(Qt.resolvedUrl("RoutePage.qml"), {
            app: page.app
        });
    }

    function openPlace() {
        pageStack.push(Qt.resolvedUrl("PlacePage.qml"), {
            app: page.app
        });
    }

    function openMenu() {
        const shown = acts.map(a => a.off ? null : a);
        if (scene !== "map")
            shown.push(action("", "search", qsTr("Search"), "/", () => app.openSearch()), action("", "add", qsTr("Closer"), "Z", () => zoom(1)), action("", "minus", qsTr("Farther"), "X", () => zoom(-1)));
        menu.show(qsTr("Maps"), shown);
    }

    objectName: "mapPage"
    steps: true
    keyed: event => {
        const by = {
            [Qt.Key_Left]: [-1, 0],
            [Qt.Key_Right]: [1, 0],
            [Qt.Key_Up]: [0, -1],
            [Qt.Key_Down]: [0, 1]
        }[event.key];
        if (by) {
            app.mapCall("panBy", by[0] * Math.round(48 * u), by[1] * Math.round(48 * u));
            return true;
        }
        if (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier))
            return false;
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            if (!event.isAutoRepeat)
                pick(scene === "map" && app.resumable ? "" : acts[0].id);
            if (!event.isAutoRepeat && scene === "map" && app.resumable)
                app.resumeDirections();
            return true;
        case Qt.Key_Menu:
            openMenu();
            return true;
        case Qt.Key_Space:
            app.locateMe();
            return true;
        case Qt.Key_Plus:
        case Qt.Key_Minus:
            zoom(event.key === Qt.Key_Plus ? 1 : -1);
            return true;
        }
        const letter = event.text.toUpperCase();
        if (letter.trim() === "" || letter < " ")
            return false;
        if (scene === "map") {
            app.openSearch(event.text);
            return true;
        }
        if (letter === "Z" || letter === "X")
            zoom(letter === "Z" ? 1 : -1);
        else if (letter === "/" && !event.isAutoRepeat)
            app.openSearch();
        else if (!event.isAutoRepeat)
            pick((acts.find(a => a.key === letter) || {}).id);
        return true;
    }

    // The keys stay the page's when the map is touched.
    Loader {
        id: map

        objectName: "mapLoader"
        width: parent.width
        height: bar.y
        source: page.app.mapSource
        onLoaded: page.app.attachMap(item)
        onActiveFocusChanged: if (activeFocus)
            page.forceActiveFocus()
    }
    Text {
        anchors.centerIn: map
        visible: !page.app.mapReady && page.app.mapError === ""
        text: qsTr("Loading map")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 17 * page.u
    }
    // The map's data asks for this line.
    Text {
        anchors {
            right: parent.right
            rightMargin: 6 * page.u
            bottom: card.visible ? card.top : bar.top
            bottomMargin: 3 * page.u
        }
        visible: page.app.mapReady
        text: "© OpenStreetMap" // i18n: literal (the credit that the map data asks for)
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 11 * page.u
    }
    Rectangle {
        objectName: "mapError"
        anchors.fill: map
        visible: page.app.mapError !== ""
        color: Look.black

        EmptyNote {
            u: page.u
            title: page.app.mapUnavailable ? qsTr("This phone can't draw the map yet") : qsTr("Can't show the map")
            text: page.app.mapUnavailable ? qsTr("You can still search for places and get spoken directions.") : qsTr("Press here to try again, or close and open Maps.")
        }
        MouseArea {
            objectName: "retryMap"
            anchors.fill: parent
            enabled: !page.app.mapUnavailable
            onClicked: page.app.retryMap()
        }
    }

    // Over the map's top: the search, or the next turn.
    Rectangle {
        id: top

        objectName: "mapTop"
        width: parent.width
        height: page.scene === "driving" || page.scene === "start" ? Math.max(64 * page.u, turn.height + 16 * page.u) : 46 * page.u
        visible: page.scene !== "arrived"
        color: Look.raised

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Look.line
        }
        MouseArea {
            objectName: "searchButton"
            anchors.fill: parent
            Accessible.role: Accessible.Button
            Accessible.name: page.scene === "driving" ? distance.text + ", " + instruction.text : instruction.text
            Accessible.onPressAction: clicked(null)
            onClicked: {
                if (page.scene === "driving" || page.scene === "route")
                    page.openRoute();
                else if (page.scene !== "start")
                    page.app.openSearch();
            }
        }
        SableIcon {
            id: glyph

            x: 16 * page.u
            anchors.verticalCenter: parent.verticalCenter
            visible: page.scene !== "driving"
            name: page.scene === "start" ? "pin" : page.scene === "map" ? "search" : "place"
            size: 22 * page.u
            color: page.scene === "map" ? Look.muted : Look.accent
        }
        Icon {
            id: arrow

            x: 12 * page.u
            anchors.verticalCenter: parent.verticalCenter
            visible: page.scene === "driving"
            width: 40 * page.u
            height: width
            sourceSize: Qt.size(width, width)
            source: visible && page.app.nextManeuver ? Logic.maneuverIcon(page.app.nextManeuver.type) : ""
            color: Look.accent
        }
        Column {
            id: turn

            x: (page.scene === "driving" ? 64 : 50) * page.u
            width: parent.width - x - 12 * page.u
            anchors.verticalCenter: parent.verticalCenter

            Text {
                id: distance

                objectName: "navDistance"
                visible: page.scene === "driving"
                text: Logic.formatDistance(page.app.distanceToNext)
                color: Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 26 * page.u
            }
            Text {
                id: instruction

                objectName: "navInstruction"
                width: parent.width
                text: {
                    switch (page.scene) {
                    case "driving":
                        return page.app.nextManeuver ? page.app.nextManeuver.instruction : "";
                    case "start":
                        return qsTr("Your place isn't known yet. Press the map where the route should start.");
                    case "map":
                        return qsTr("Type to search for a place");
                    }
                    return page.place ? page.place.name : "";
                }
                textFormat: Text.PlainText
                wrapMode: page.scene === "driving" || page.scene === "start" ? Text.Wrap : Text.NoWrap
                maximumLineCount: wrapMode === Text.Wrap ? 3 : 1
                elide: Text.ElideRight
                color: page.scene === "map" ? Look.muted : Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * page.u
            }
        }
    }

    // Over its bottom: what was found, and how far.
    Rectangle {
        id: card

        objectName: "mapCard"
        width: parent.width
        height: lines.height + 16 * page.u
        anchors.bottom: bar.top
        visible: first.text !== ""
        color: Look.raised

        Rectangle {
            width: parent.width
            height: 1
            color: Look.line
        }
        MouseArea {
            objectName: "cardButton"
            anchors.fill: parent
            Accessible.role: Accessible.Button
            Accessible.name: first.text + ", " + second.text
            Accessible.onPressAction: clicked(null)
            onClicked: {
                if (page.scene === "map" && page.app.resumable)
                    page.app.resumeDirections();
                else if (page.scene === "place")
                    page.openPlace();
                else if (page.scene === "route" || page.scene === "driving")
                    page.openRoute();
            }
        }
        Column {
            id: lines

            x: 16 * page.u
            y: 8 * page.u
            width: parent.width - x - (dismiss.visible ? 56 : 16) * page.u

            Text {
                id: first

                objectName: "cardTitle"
                width: parent.width
                text: {
                    switch (page.scene) {
                    case "place":
                        return Logic.placeLine(page.place) || page.place.name;
                    case "route":
                        return Logic.formatDuration(page.app.currentRoute ? page.app.currentRoute.duration : 0);
                    case "driving":
                        return Logic.formatDuration(page.app.remainingRoute.time);
                    case "arrived":
                        return page.place ? qsTr("You've arrived at %1").arg(page.place.name) : qsTr("You've arrived");
                    case "map":
                        return page.app.resumable ? qsTr("Go on to %1").arg(page.app.resumable.place.name) : page.app.compassNeedsCalibration ? qsTr("Which way are you facing?") : "";
                    }
                    return "";
                }
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: page.scene === "route" || page.scene === "driving" ? Look.accent : Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: (page.scene === "place" ? 15 : 19) * page.u
            }
            Text {
                id: second

                objectName: "cardDetail"
                width: parent.width
                visible: text !== ""
                text: {
                    if (page.scene === "route" && page.app.currentRoute) {
                        const via = Logic.via(page.app.maneuvers);
                        const far = Logic.formatDistance(page.app.currentRoute.distance);
                        return via ? qsTr("%1 via %2").arg(far).arg(via) : far;
                    }
                    if (page.scene === "driving")
                        return Logic.formatDistance(page.app.remainingRoute.distance) + (page.place ? " · " + page.place.name : "");
                    if (page.scene === "map" && page.app.resumable)
                        return qsTr("The route Maps was closed on");
                    if (page.scene === "map" && page.app.compassNeedsCalibration)
                        return qsTr("Move the phone in a figure eight to show it.");
                    return "";
                }
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * page.u
            }
        }
        MouseArea {
            id: dismiss

            objectName: "dismissResume"
            anchors.right: parent.right
            width: 48 * page.u
            height: parent.height
            visible: page.scene === "map" && page.app.resumable !== null
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("Dismiss")
            Accessible.onPressAction: clicked(null)
            onClicked: page.app.dismissResume()

            SableIcon {
                anchors.centerIn: parent
                name: "close"
                size: 22 * page.u
                color: Look.muted
            }
        }
    }

    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: page.acts
        onPicked: id => page.pick(id)
    }
}
