pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// Up to five actions along the bottom: an icon over its name.
Rectangle {
    id: bar

    property real u: 1
    // [{ id, icon, name, on, alert, off }]; `on` in the accent colour, `off`
    // cannot be used now.
    property var actions: []

    signal picked(string id)

    height: 54 * u
    color: Look.raised

    Row {
        anchors.fill: parent

        Repeater {
            model: bar.actions

            MouseArea {
                id: action

                required property var modelData
                readonly property color tint: modelData.alert ? Look.alert : modelData.on ? Look.accent : Look.ink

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
                    anchors.fill: parent
                    color: Look.line
                    visible: action.pressed
                }
                MediaIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 5 * bar.u
                    name: action.modelData.icon
                    size: 25 * bar.u
                    filled: action.modelData.on === true || action.modelData.alert === true
                    color: action.tint
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 5 * bar.u
                    text: action.modelData.name
                    color: action.tint
                    font.family: Theme.fontFamily
                    font.pixelSize: 12 * bar.u
                }
            }
        }
    }
}
