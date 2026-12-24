pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0

// A game's rules, a page at a time, and its keys on the last.
FocusScope {
    id: how

    property real u: 1
    property var game
    property int at: 0
    readonly property int count: game.pages.length + 1
    readonly property bool onKeys: at >= game.pages.length

    signal closed

    objectName: "howToPlay"
    onVisibleChanged: if (visible)
        at = 0
    onAtChanged: flick.contentY = 0

    function turn(by) {
        at = Math.max(0, Math.min(count - 1, at + by));
    }

    Keys.onPressed: event => {
        const line = 60 * u;
        const end = Math.max(0, flick.contentHeight - flick.height);
        switch (event.key) {
        case Qt.Key_Left:
            turn(-1);
            break;
        case Qt.Key_Right:
        case Qt.Key_Space:
            turn(1);
            break;
        case Qt.Key_Up:
            flick.contentY = Math.max(0, flick.contentY - line);
            break;
        case Qt.Key_Down:
            flick.contentY = Math.min(end, flick.contentY + line);
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            closed();
            break;
        default:
            return;
        }
        event.accepted = true;
    }

    Item {
        id: top

        x: 20 * how.u
        width: parent.width - 2 * x
        height: 34 * how.u

        Said {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("%1: how to play").arg(how.game.title)
            color: how.game.accent
            font.pixelSize: 13 * how.u
            font.weight: Font.Bold
        }
        Said {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("%1 of %2").arg(how.at + 1).arg(how.count)
            color: how.game.muted
            font.pixelSize: 12 * how.u
        }
    }
    Flickable {
        id: flick

        anchors {
            top: top.bottom
            bottom: foot.top
            left: parent.left
            right: parent.right
        }
        contentHeight: body.height + 8 * how.u
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Column {
            id: body

            x: 20 * how.u
            width: parent.width - 2 * x
            spacing: 7 * how.u

            Said {
                objectName: "howTitle"
                width: parent.width
                text: how.onKeys ? qsTr("The keys") : how.game.pages[how.at].title
                font.pixelSize: 19 * how.u
                font.weight: Font.Bold
            }
            Repeater {
                model: how.onKeys ? [] : how.game.pages[how.at].rules

                Item {
                    id: rule

                    required property string modelData
                    required property int index

                    width: body.width
                    height: Math.max(words.height, 20 * how.u)

                    Rectangle {
                        width: 20 * how.u
                        height: width
                        radius: width / 2
                        color: how.game.accent

                        Said {
                            anchors.centerIn: parent
                            text: rule.index + 1
                            color: how.game.bar
                            font.pixelSize: 11 * how.u
                            font.weight: Font.Bold
                        }
                    }
                    Said {
                        id: words

                        x: 29 * how.u
                        width: parent.width - x
                        text: rule.modelData
                        wrapMode: Text.Wrap
                        font.pixelSize: 13.5 * how.u
                    }
                }
            }
            Repeater {
                model: how.onKeys ? how.game.keys : []

                Item {
                    id: key

                    required property var modelData

                    width: body.width
                    height: Math.max(what.height, which.height) + 3 * how.u

                    Said {
                        id: what

                        width: 118 * how.u
                        text: key.modelData[0]
                        wrapMode: Text.Wrap
                        color: how.game.muted
                        font.pixelSize: 13.5 * how.u
                    }
                    Said {
                        id: which

                        x: 124 * how.u
                        width: parent.width - x
                        text: key.modelData[1]
                        wrapMode: Text.Wrap
                        font.pixelSize: 13.5 * how.u
                        font.weight: Font.DemiBold
                    }
                }
            }
        }
    }
    Item {
        id: foot

        anchors.bottom: parent.bottom
        width: parent.width
        height: 34 * how.u

        Repeater {
            model: [[qsTr("Back"), -1], [qsTr("Close"), 0], [qsTr("Next"), 1]]

            MouseArea {
                id: turner

                required property var modelData
                required property int index
                readonly property int by: modelData[1]

                x: index * width
                width: foot.width / 3
                height: foot.height
                enabled: by === 0 || (by < 0 ? how.at > 0 : how.at < how.count - 1)
                opacity: enabled ? 1 : 0.35
                onClicked: by === 0 ? how.closed() : how.turn(by)

                Said {
                    anchors.centerIn: parent
                    text: turner.modelData[0]
                    color: how.game.accent
                    font.pixelSize: 13 * how.u
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    component Said: Text {
        color: "#FFFFFF"
        textFormat: Text.PlainText
        font.family: Theme.fontFamily
    }
}
