pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import "Look.js" as Look

// The menu at the right edge: a page's own, or a row's. The trackpad or the
// arrows move in it, Enter picks, Back closes it.
Item {
    id: menu

    property real u: 1
    property string title
    property var items: [] // [{ icon, name, act, key }], key the one that does it without the menu
    property Item _before: null
    readonly property bool open: items.length > 0
    property alias current: list.currentIndex
    property int last: 0 // the item picked last

    // `items` without the null ones, which stand for what does not apply.
    function show(title, items) {
        _before = Window.activeFocusItem;
        menu.title = title;
        menu.items = items.filter(i => i);
        list.currentIndex = 0;
        list.positionViewAtBeginning();
        list.forceActiveFocus();
    }

    function close() {
        items = [];
        if (_before)
            _before.forceActiveFocus();
        _before = null;
    }

    function pick(index) {
        last = index;
        const act = items[index].act;
        close();
        act();
    }

    anchors.fill: parent
    visible: open
    z: 100

    M.TrackpadSteps {
        active: menu.open
    }

    MouseArea {
        anchors.fill: parent
        onClicked: menu.close()

        Rectangle {
            anchors.fill: parent
            color: Look.black
            opacity: 0.6
        }
    }
    Rectangle {
        anchors.right: parent.right
        width: Math.min(parent.width * 0.72, 300 * menu.u)
        height: parent.height
        color: Look.raised

        MouseArea {
            anchors.fill: parent
        }
        Rectangle {
            width: 1
            height: parent.height
            color: Look.outline
        }
        Text {
            id: heading

            x: 16 * menu.u
            width: parent.width - 2 * x
            height: visible ? 38 * menu.u : 0
            visible: text !== ""
            verticalAlignment: Text.AlignVCenter
            text: menu.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 15 * menu.u
        }
        ListView {
            id: list

            objectName: "menuList"
            anchors {
                top: heading.bottom
                bottom: parent.bottom
            }
            width: parent.width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: menu.items
            Keys.onPressed: event => {
                switch (event.key) {
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Select:
                    if (!event.isAutoRepeat)
                        menu.pick(currentIndex);
                    break;
                case Qt.Key_Up:
                    decrementCurrentIndex();
                    break;
                case Qt.Key_Down:
                    incrementCurrentIndex();
                    break;
                default:
                    menu.close();
                }
                event.accepted = true;
            }
            delegate: MouseArea {
                id: item

                required property var modelData
                required property int index
                readonly property bool lit: pressed || ListView.isCurrentItem

                objectName: "menuItem"
                width: list.width
                height: 42 * menu.u
                onClicked: menu.pick(index)
                Accessible.role: Accessible.MenuItem
                Accessible.name: modelData.name
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: 1
                    color: Look.accent
                    visible: item.lit
                }
                SableIcon {
                    x: 16 * menu.u
                    anchors.verticalCenter: parent.verticalCenter
                    name: item.modelData.icon
                    size: 22 * menu.u
                    color: item.lit ? Look.black : Look.ink
                }
                Text {
                    x: 50 * menu.u
                    width: parent.width - x - (key.visible ? key.width + 22 * menu.u : 12 * menu.u)
                    anchors.verticalCenter: parent.verticalCenter
                    text: item.modelData.name
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: item.lit ? Look.black : Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 17 * menu.u
                }
                Text {
                    id: key

                    anchors {
                        right: parent.right
                        rightMargin: 14 * menu.u
                        verticalCenter: parent.verticalCenter
                    }
                    visible: text !== ""
                    text: item.modelData.key || ""
                    color: item.lit ? Look.black : Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * menu.u
                }
            }
        }
    }
}
