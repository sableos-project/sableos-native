import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.Configuration 1.0
import Nemo.DBus 2.0
import Nemo.KeepAlive 1.2
import Nemo.Ngf 1.0
import MarathonApp.Games

// Sable Games: every game in one app. The games are core/, in Rust; the pages
// here choose one, and stand around it while it is played.
ApplicationWindow {
    id: root

    readonly property var catalog: reader.catalog
    // The game last opened, kept as it was left until another is.
    property PlayPage playing: null
    property alias recent: recentStore.value
    // The accelerometer is the shell's, and asked for only by the tilt games.
    property bool mayTilt: false
    readonly property bool tilting: playing !== null && playing.wantsTilt && Application.state === Qt.ApplicationActive

    appId: "games"
    onTiltingChanged: {
        if (tilting && !mayTilt) {
            if (Permissions.hasPermission(appId, "sensors"))
                mayTilt = true;
            else
                Permissions.requestPermission(appId, "sensors");
        }
    }

    function find(id) {
        return catalog.find(g => g.id === id) || null;
    }

    // The choice made on a game's title menu.
    function choice(game) {
        const kept = JSON.parse(choiceStore.value)[game.id];
        return kept === undefined ? (game.choice ? game.choice.first : 0) : kept;
    }

    function choose(game, value) {
        const all = JSON.parse(choiceStore.value);
        all[game.id] = value;
        choiceStore.value = JSON.stringify(all);
    }

    function open(id) {
        const game = find(id);
        if (!game)
            return;
        if (playing === null || playing.game.id !== id) {
            const old = playing;
            playing = playPage.createObject(root, {
                app: root,
                game: game
            });
            if (old)
                old.destroy();
        }
        recentStore.value = [id].concat(recentStore.value.filter(r => r !== id)).slice(0, 6);
        pageStack.push(playing);
    }

    GameView {
        id: reader

        visible: false
    }
    ConfigurationValue {
        id: recentStore

        key: "/apps/games/recent"
        defaultValue: []
    }
    ConfigurationValue {
        id: choiceStore

        key: "/apps/games/choices"
        defaultValue: "{}"
    }
    Component {
        id: playPage

        PlayPage {}
    }

    Connections {
        target: Permissions

        function onPermissionGranted(appId, permission) {
            if (appId === root.appId && permission === "sensors")
                root.mayTilt = true;
        }
    }
    DBusInterface {
        id: sensor

        readonly property bool reading: root.tilting && root.mayTilt

        // Which way is up, across the screen, along it and out of it.
        function upChanged(x, y, z) {
            if (root.playing)
                root.playing.lean(x, y, z);
        }

        service: "org.marathonos.Shell"
        path: "/org/marathonos/Shell/Sensor"
        iface: "org.marathonos.Shell.Sensor1"
        signalsEnabled: reading
        onReadingChanged: call(reading ? "StartCompass" : "StopCompass", [])
    }
    DisplayBlanking {
        preventBlanking: root.playing !== null && root.playing.running
    }
    NonGraphicalFeedback {
        id: weak

        event: "feedback_press_weak"
    }
    NonGraphicalFeedback {
        id: strong

        event: "feedback_press"
    }

    function feel(strength) {
        (strength > 0.45 ? strong : weak).play();
    }

    // The game last opened, by its picture and its name.
    cover: Component {
        CoverBackground {
            id: cover

            readonly property var game: root.find(root.recent[0] || "")

            Column {
                visible: cover.game !== null
                anchors.centerIn: parent
                width: parent.width - 2 * Theme.paddingMedium
                spacing: Theme.paddingMedium

                GameIcon {
                    objectName: "coverPicture"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width, cover.height * 0.6)
                    height: width
                    game: cover.game ? cover.game.id : ""
                }
                Label {
                    objectName: "coverName"
                    width: parent.width
                    text: cover.game ? cover.game.title : ""
                    horizontalAlignment: Text.AlignHCenter
                    truncationMode: TruncationMode.Fade
                }
            }
            CoverPlaceholder {
                visible: cover.game === null
                text: qsTr("Games")
                icon.source: "image://theme/icon-l-game"
            }
        }
    }
    initialPage: Component {
        GamesPage {
            app: root
        }
    }
}
