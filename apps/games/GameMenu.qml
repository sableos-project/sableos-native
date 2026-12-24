pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import MarathonApp.Games

// A game's title menu, or its pause menu.
FocusScope {
    id: menu

    property var page
    property string kind: "title"
    readonly property real u: page.u
    readonly property var game: page.game
    readonly property var items: page.menuItems(kind)
    property int at: 0

    objectName: "gameMenu"

    function show(kind) {
        menu.kind = kind;
        at = 0;
        forceActiveFocus();
    }

    Keys.onPressed: event => {
        const pick = !event.isAutoRepeat && [Qt.Key_Return, Qt.Key_Enter, Qt.Key_Select, Qt.Key_Space].indexOf(event.key) >= 0;
        if (pick)
            items[at][1]();
        else if (event.key === Qt.Key_Up)
            at = Math.max(0, at - 1);
        else if (event.key === Qt.Key_Down)
            at = Math.min(items.length - 1, at + 1);
        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            if (items[at].length > 2)
                page.turn(event.key === Qt.Key_Left ? -1 : 1);
        } else if (event.key === Qt.Key_P && kind === "pause")
            page.play();
        else
            return;
        event.accepted = true;
    }

    // The row chosen by the keys stays in sight.
    onAtChanged: reveal()

    function reveal() {
        const row = rows.itemAt(at);
        if (!row)
            return;
        const y = all.y + row.y;
        const edge = 12 * u;
        view.contentY = Math.max(0, Math.min(Math.max(view.contentY, y + row.height + edge - view.height), at === 0 ? 0 : y - edge));
    }

    Flickable {
        id: view

        anchors.fill: parent
        contentHeight: Math.max(height, all.height + 24 * menu.u)
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Column {
            id: all

            x: 24 * menu.u
            y: Math.max(12 * menu.u, (parent.height - height) / 2)
            width: parent.width - 2 * x
            spacing: 5 * menu.u
            onPositioningComplete: menu.reveal()

            Item {
                width: parent.width
                height: Math.max(names.height, picture.height)

                Column {
                    id: names

                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - picture.width - 12 * menu.u

                    Text {
                        text: menu.kind === "pause" ? qsTr("Paused") : qsTr("Sable Games")
                        color: menu.game.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 12 * menu.u
                        font.letterSpacing: 2 * menu.u
                        font.weight: Font.Bold
                        font.capitalization: Font.AllUppercase
                    }
                    Text {
                        width: parent.width
                        text: menu.game.title
                        color: "#FFFFFF"
                        wrapMode: Text.Wrap
                        font.family: Theme.fontFamily
                        font.pixelSize: (text.length > 14 ? 22 : 30) * menu.u
                        font.weight: Font.Bold
                    }
                    Text {
                        width: parent.width
                        visible: menu.kind !== "pause"
                        text: menu.game.tagline
                        color: menu.game.muted
                        wrapMode: Text.Wrap
                        font.family: Theme.fontFamily
                        font.pixelSize: 13 * menu.u
                    }
                }
                GameIcon {
                    id: picture

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 74 * menu.u
                    height: width
                    game: menu.game.id
                }
            }
            Item {
                width: 1
                height: 3 * menu.u
            }
            Repeater {
                id: rows

                model: menu.items

                MouseArea {
                    id: row

                    required property var modelData
                    required property int index
                    readonly property bool lit: index === menu.at

                    objectName: "menuRow" + index
                    width: all.width * 0.68
                    height: (menu.items.length > 6 ? 27 : 32) * menu.u
                    onClicked: {
                        menu.at = index;
                        modelData[1]();
                    }
                    Accessible.role: Accessible.MenuItem
                    Accessible.name: modelData[0] + (modelData.length > 2 ? ", " + modelData[2] : "")
                    Accessible.onPressAction: clicked(null)

                    Rectangle {
                        anchors.fill: parent
                        radius: 8 * menu.u
                        color: row.lit ? menu.game.accent : menu.game.bar
                        border.width: Math.max(1, menu.u * 0.5)
                        border.color: Qt.alpha(menu.game.accent, row.lit ? 1 : 0.35)
                    }
                    Text {
                        x: 12 * menu.u
                        width: parent.width - 2 * x - value.width
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData[0]
                        elide: Text.ElideRight
                        color: row.lit ? menu.game.bar : "#FFFFFF"
                        font.family: Theme.fontFamily
                        font.pixelSize: 14 * menu.u
                        font.weight: Font.DemiBold
                    }
                    Text {
                        id: value

                        anchors {
                            right: parent.right
                            rightMargin: 12 * menu.u
                            verticalCenter: parent.verticalCenter
                        }
                        text: row.modelData[2] || ""
                        color: row.lit ? menu.game.bar : menu.game.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 13 * menu.u
                    }
                }
            }
        }
    }
}
