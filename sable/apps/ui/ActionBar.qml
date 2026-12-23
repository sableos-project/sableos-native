pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// The bar along the bottom: a page's views and its actions. The view shown is
// in the accent colour with a line over it; `main`, at most one, is the
// round button.
Rectangle {
    id: bar

    property real u: 1
    property var actions: [] // [{ id, icon, name, on, off, main, count }]

    signal picked(string id)

    height: 48 * u
    color: Look.raised

    Rectangle {
        width: parent.width
        height: 1
        color: Look.line
    }
    Row {
        anchors.fill: parent

        Repeater {
            model: bar.actions

            MouseArea {
                id: action

                required property var modelData
                readonly property bool main: modelData.main === true

                objectName: "action-" + modelData.id
                width: bar.width / bar.actions.length
                height: bar.height
                enabled: !modelData.off
                opacity: enabled ? 1 : 0.4
                onClicked: bar.picked(modelData.id)
                Accessible.role: Accessible.Button
                Accessible.name: modelData.name
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(parent.width, 76 * bar.u)
                    height: 3 * bar.u
                    color: Look.accent
                    visible: action.modelData.on === true
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 6 * bar.u
                    width: 48 * bar.u
                    height: width
                    radius: width / 2
                    color: action.pressed ? Look.ink : Look.accent
                    visible: action.main

                    SableIcon {
                        anchors.centerIn: parent
                        name: action.modelData.icon
                        size: 25 * bar.u
                        color: Look.black
                    }
                }
                SableIcon {
                    id: glyph

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 7 * bar.u
                    visible: !action.main
                    name: action.modelData.icon
                    size: 22 * bar.u
                    color: action.pressed || action.modelData.on ? Look.accent : Look.ink
                }
                Rectangle {
                    anchors.left: glyph.right
                    anchors.leftMargin: -6 * bar.u
                    y: 5 * bar.u
                    width: Math.max(height, count.implicitWidth + 6 * bar.u)
                    height: 14 * bar.u
                    radius: height / 2
                    color: Look.accent
                    visible: action.modelData.count > 0

                    Text {
                        id: count

                        anchors.centerIn: parent
                        text: action.modelData.count || ""
                        color: Look.black
                        font.family: Theme.fontFamily
                        font.pixelSize: 10 * bar.u
                        font.weight: Font.DemiBold
                    }
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 3 * bar.u
                    visible: !action.main
                    text: action.modelData.name
                    color: glyph.color
                    font.family: Theme.fontFamily
                    font.pixelSize: 11 * bar.u
                }
            }
        }
    }
}
