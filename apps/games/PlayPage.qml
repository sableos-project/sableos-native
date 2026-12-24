pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonApp.Games

// A game, with the menus around it in its own colours. The game stays as it
// was under a menu.
Page {
    id: page

    property var app
    property var game
    // "title", "play", "pause" or "how".
    property string shown: "title"
    property string _under: "title"
    property bool begun: false
    readonly property bool running: shown === "play" && status === PageStatus.Active
    readonly property bool wantsTilt: running && game.group === "Tilt"
    readonly property real u: Math.min(width, height * 1.25) / 360

    objectName: "playPage"
    allowedOrientations: Orientation.All
    showNavigationIndicator: false
    // Back in a game is its menu; from there it is the list.
    backNavigation: shown === "title"
    onStatusChanged: {
        if (status === PageStatus.Active)
            settle();
        else if (status === PageStatus.Inactive)
            view.keep();
    }
    onShownChanged: settle()

    function settle() {
        if (shown === "play")
            view.forceActiveFocus();
        else if (shown === "how")
            how.forceActiveFocus();
        else
            menu.show(shown);
    }

    function play() {
        begun = true;
        shown = "play";
    }

    function fresh() {
        view.restart();
        play();
    }

    function explain() {
        _under = shown;
        shown = "how";
    }

    // Back, by the key or the edge.
    function leave() {
        if (shown === "how")
            shown = _under;
        else if (shown === "pause")
            shown = "title";
        else if (shown === "play")
            view.back() || (shown = "title");
        else
            pageStack.pop();
    }

    function lean(x, y, z) {
        // Up is against the fall of a ball. Held at a reading angle is level.
        view.tilt(-x, y - 0.35);
    }

    function menuItems(kind) {
        const items = [];
        const choice = game.choice;
        if (kind === "pause") {
            items.push([qsTr("Resume"), play]);
            for (const extra of view.extras) {
                items.push([extra.label, () => {
                        view.act(extra.id);
                        page.play();
                    }]);
            }
            items.push([qsTr("New game"), fresh]);
            items.push([qsTr("How to play"), explain]);
            items.push([qsTr("Quit to the title"), () => page.shown = "title"]);
            return items;
        }
        items.push([begun ? qsTr("Continue") : qsTr("Play"), play]);
        if (begun)
            items.push([qsTr("New game"), fresh]);
        if (choice)
            items.push([choice.name, () => page.turn(1), choice.values[app.choice(game)]]);
        items.push([qsTr("How to play"), explain]);
        items.push([qsTr("All games"), () => pageStack.pop()]);
        return items;
    }

    function turn(by) {
        const n = game.choice.values.length;
        app.choose(game, (app.choice(game) + by + n) % n);
    }

    // The page's own Escape goes back from the title menu.
    Keys.onEscapePressed: event => {
        if (!event.isAutoRepeat && shown !== "title")
            leave();
    }

    Rectangle {
        anchors.fill: parent
        color: page.game.field
    }
    GameView {
        id: view

        objectName: "gameView"
        anchors.fill: parent
        option: page.app.choice(page.game)
        game: page.game.id
        playing: page.running
        onPauseAsked: page.shown = "pause"
        onMenuAsked: page.shown = "title"
        onFelt: strength => page.app.feel(strength)
    }
    // The trackpad plays as the arrow keys do, and moves in the menus.
    TrackpadSteps {
        active: page.status === PageStatus.Active
    }
    FrameAnimation {
        running: page.running && view.live
        onTriggered: view.tick(Math.min(frameTime, 0.05))
    }
    // The app was left: come back to a paused game, not a lost one.
    Connections {
        target: Qt.application

        function onStateChanged() {
            if (Qt.application.state !== Qt.ApplicationActive && page.shown === "play" && view.live)
                page.shown = "pause";
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: page.shown !== "play"
        color: page.game.field
        opacity: page.shown === "pause" ? 0.94 : 1

        MouseArea {
            anchors.fill: parent
        }
    }
    GameMenu {
        id: menu

        anchors.fill: parent
        visible: page.shown === "title" || page.shown === "pause"
        page: page
    }
    HowToPlay {
        id: how

        anchors.fill: parent
        visible: page.shown === "how"
        u: page.u
        game: page.game
        onClosed: page.leave()
    }
}
