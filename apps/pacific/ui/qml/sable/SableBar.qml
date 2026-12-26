pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// The browser's bar: back, the site, the open tabs and the menu. It covers
// Marathon's AddressBar, whose state and signals it uses.
Rectangle {
    id: face

    property var over
    readonly property real u: units.u

    height: 44 * u
    color: Look.raised

    ScreenUnits {
        id: units

        across: face.width
        down: face.height
    }
    component Press: MouseArea {
        property string icon

        width: 44 * face.u
        height: parent.height
        Accessible.role: Accessible.Button
        Accessible.onPressAction: clicked(null)

        Rectangle {
            anchors.fill: parent
            color: Look.accent
            visible: parent.pressed
        }
        SableIcon {
            anchors.centerIn: parent
            name: parent.icon
            size: 24 * face.u
            color: parent.pressed ? Look.black : parent.enabled ? Look.ink : Look.outline
        }
    }

    Rectangle {
        width: parent.width
        height: 1
        color: Look.line
    }
    Row {
        id: row

        x: 8 * face.u
        width: parent.width - 2 * x
        height: parent.height
        spacing: 4 * face.u

        Press {
            objectName: "sableBack"
            icon: "back"
            enabled: face.over.canGoBack
            Accessible.name: qsTr("Back")
            onClicked: face.over.view.goBack()
        }
        Item {
            width: row.width - (reader.visible ? 4 : 3) * (44 + 4) * face.u
            height: parent.height

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 34 * face.u
                color: gesture.pressed ? Look.line : Look.black
                border {
                    width: 1
                    color: Look.outline
                }

                // How much of the page is here.
                Rectangle {
                    objectName: "sableProgress"
                    anchors.bottom: parent.bottom
                    width: parent.width * face.over.progress
                    height: 3 * face.u
                    color: Look.accent
                    visible: face.over.loading
                }
                SableIcon {
                    id: lock

                    x: 12 * face.u
                    anchors.verticalCenter: parent.verticalCenter
                    name: !face.over.webPage ? "search" : face.over.insecure ? "alert" : "lock"
                    size: 16 * face.u
                    color: face.over.webPage && face.over.insecure ? Look.alert : Look.ink
                }
                Text {
                    objectName: "sableSite"
                    anchors {
                        left: lock.right
                        leftMargin: 8 * face.u
                        right: parent.right
                        rightMargin: 8 * face.u
                        verticalCenter: parent.verticalCenter
                    }
                    text: face.over.siteText !== "" ? face.over.siteText : qsTr("Search or address")
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: face.over.siteText !== "" ? Look.ink : Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 16 * face.u
                }
            }
            // The site's own page, from the padlock.
            MouseArea {
                objectName: "sableLock"
                z: 1
                width: 36 * face.u
                height: parent.height
                enabled: face.over.webPage
                onClicked: face.over.shieldClicked()
                Accessible.role: Accessible.Button
                Accessible.name: qsTr("About this site")
                Accessible.onPressAction: clicked(null)
            }
            // A tap types an address; sideways goes to the next tab, up to
            // all of them, as Marathon's bar does.
            MouseArea {
                id: gesture

                property point from
                property point last
                property double at
                property real vx
                property real vy
                property bool dragging

                objectName: "sableAddress"
                anchors.fill: parent
                preventStealing: dragging
                Accessible.role: Accessible.Button
                Accessible.name: qsTr("Address")
                Accessible.onPressAction: face.over.addressClicked()

                onPressed: mouse => {
                    from = last = Qt.point(mouse.x, mouse.y);
                    at = Date.now();
                    vx = vy = 0;
                    dragging = false;
                }
                onPositionChanged: mouse => {
                    const now = Date.now();
                    const by = Math.max(1, now - at);
                    vx = 0.7 * vx + 0.3 * (mouse.x - last.x) * 1000 / by;
                    vy = 0.7 * vy + 0.3 * (mouse.y - last.y) * 1000 / by;
                    last = Qt.point(mouse.x, mouse.y);
                    at = now;
                    if (!dragging && Math.abs(mouse.x - from.x) + Math.abs(mouse.y - from.y) > Theme.startDragDistance) {
                        dragging = true;
                        face.over.dragStarted();
                    }
                    if (dragging)
                        face.over.dragMoved(mouse.x - from.x, mouse.y - from.y);
                }
                onReleased: mouse => {
                    if (dragging)
                        face.over.dragEnded(mouse.x - from.x, mouse.y - from.y, vx, vy);
                    else
                        face.over.addressClicked();
                    dragging = false;
                }
                onCanceled: {
                    if (dragging)
                        face.over.dragEnded(0, 0, 0, 0);
                    dragging = false;
                }
            }
        }
        Press {
            id: reader

            objectName: "sableReader"
            icon: "open-book"
            visible: face.over.reader
            Accessible.name: qsTr("Reader")
            onClicked: face.over.readerClicked()
        }
        Press {
            id: tabs

            objectName: "sableTabs"
            Accessible.name: qsTr("%1 tabs").arg(face.over.tabCount)
            onClicked: face.over.tabsClicked()
            onPressAndHold: face.over.tabsHeld()

            Rectangle {
                anchors.centerIn: parent
                width: 22 * face.u
                height: width
                radius: 2 * face.u
                color: face.over.privateTab ? Look.ink : "transparent"
                border {
                    width: 1.5 * face.u
                    color: tabs.pressed ? Look.black : Look.ink
                }

                Text {
                    objectName: "sableTabCount"
                    anchors.centerIn: parent
                    text: face.over.tabCount > 99 ? "99" : face.over.tabCount
                    color: face.over.privateTab || tabs.pressed ? Look.black : Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 13 * face.u
                }
            }
        }
        Press {
            objectName: "sableMore"
            icon: "menu"
            Accessible.name: qsTr("More")
            onClicked: face.over.menuClicked()
        }
    }
}
