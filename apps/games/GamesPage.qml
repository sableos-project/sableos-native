pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import MarathonApp.Games
import "sable/ui"
import "sable/ui/Look.js" as Look

// Every game, by kind. A letter goes to the next game it begins.
SablePage {
    id: page

    property var app
    property string group: ""
    readonly property int across: width > height * 1.5 ? 5 : width > height ? 4 : 3
    readonly property var games: {
        const all = app.catalog;
        if (group !== "")
            return all.filter(g => g.group === group);
        const first = app.recent.map(id => app.find(id)).filter(g => g);
        return first.concat(all.filter(g => app.recent.indexOf(g.id) < 0));
    }

    objectName: "gamesPage"
    steps: true
    onStatusChanged: if (status === PageStatus.Active)
        grid.forceActiveFocus()
    keyed: event => {
        const letter = event.text.toUpperCase();
        if (letter < "A" || letter > "Z")
            return false;
        for (let i = 1; i <= games.length; ++i) {
            const at = (grid.currentIndex + i) % games.length;
            if (games[at].title[0].toUpperCase() === letter) {
                grid.currentIndex = at;
                return true;
            }
        }
        return false;
    }

    function step(by) {
        const at = tabs.names.findIndex(t => t.id === group);
        const to = at + by;
        if (to >= 0 && to < tabs.names.length)
            show(tabs.names[to].id);
    }

    function show(id) {
        group = id;
        grid.currentIndex = 0;
        grid.positionViewAtBeginning();
        grid.forceActiveFocus();
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Games")
    }
    TabRow {
        id: tabs

        anchors.top: title.bottom
        width: parent.width
        u: page.u
        current: page.group
        names: [
            {
                id: "",
                name: qsTr("All")
            },
            {
                id: "Arcade",
                name: qsTr("Arcade")
            },
            {
                id: "Puzzles",
                name: qsTr("Puzzles")
            },
            {
                id: "Board",
                name: qsTr("Board")
            },
            {
                id: "Cards",
                name: qsTr("Cards")
            },
            {
                id: "Tilt",
                name: qsTr("Tilt")
            }
        ].filter(t => t.id === "" || page.app.catalog.some(g => g.group === t.id))
        onPicked: id => page.show(id)
    }
    GridView {
        id: grid

        objectName: "gamesGrid"
        anchors {
            top: tabs.bottom
            bottom: parent.bottom
            left: parent.left
            right: parent.right
            margins: 6 * page.u
        }
        clip: true
        focus: true
        boundsBehavior: Flickable.StopAtBounds
        cellWidth: Math.floor(width / page.across)
        cellHeight: cellWidth * 1.08
        model: page.games
        highlightMoveDuration: 0
        Keys.onPressed: event => {
            switch (event.key) {
            case Qt.Key_Return:
            case Qt.Key_Enter:
            case Qt.Key_Select:
            case Qt.Key_Space:
                if (!event.isAutoRepeat && currentIndex >= 0)
                    page.app.open(page.games[currentIndex].id);
                break;
            case Qt.Key_Tab:
                page.step(1);
                break;
            case Qt.Key_Backtab:
                page.step(-1);
                break;
            case Qt.Key_Right:
                if (currentIndex < count - 1)
                    ++currentIndex;
                break;
            case Qt.Key_Left:
                if (currentIndex > 0)
                    --currentIndex;
                break;
            default:
                return;
            }
            event.accepted = true;
        }
        delegate: MouseArea {
            id: tile

            required property var modelData
            required property int index
            readonly property bool lit: GridView.isCurrentItem || pressed

            objectName: "game-" + modelData.id
            width: grid.cellWidth
            height: grid.cellHeight
            onClicked: {
                grid.currentIndex = index;
                page.app.open(modelData.id);
            }
            Accessible.role: Accessible.Button
            Accessible.name: modelData.title
            Accessible.onPressAction: clicked(null)

            Rectangle {
                anchors.fill: parent
                anchors.margins: 3 * page.u
                radius: 6 * page.u
                color: tile.lit ? Look.raised : Look.black
                border.width: tile.lit ? 2 * page.u : 0
                border.color: Look.accent

                GameIcon {
                    id: picture

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 7 * page.u
                    width: Math.min(parent.width - 24 * page.u, parent.height - 38 * page.u)
                    height: width
                    game: tile.modelData.id
                }
                Text {
                    anchors {
                        top: picture.bottom
                        bottom: parent.bottom
                        left: parent.left
                        right: parent.right
                        margins: 4 * page.u
                    }
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: tile.modelData.title
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * page.u
                    minimumPixelSize: 10 * page.u
                    fontSizeMode: Text.HorizontalFit
                }
            }
        }
        VerticalScrollDecorator {}
    }
}
