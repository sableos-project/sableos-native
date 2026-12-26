pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// A row of what can be done in a call, each a picture over its name.
Row {
    id: row

    property real u: 1
    property var model: [] // [{ id, icon, name, key, on, off }]

    signal picked(string id)

    Repeater {
        model: row.model

        MouseArea {
            id: cell

            required property var modelData
            readonly property color tint: pressed || modelData.on ? Look.accent : Look.ink

            objectName: "do-" + modelData.id
            width: row.width / row.model.length
            height: row.height
            enabled: !modelData.off
            onClicked: row.picked(modelData.id)
            Accessible.role: Accessible.Button
            Accessible.name: modelData.name
            Accessible.checked: modelData.on === true
            Accessible.onPressAction: clicked(null)

            Rectangle {
                anchors.fill: parent
                color: Look.black
                border.width: 1
                border.color: Look.line
            }
            Column {
                anchors.centerIn: parent
                spacing: 3 * row.u
                opacity: cell.enabled ? 1 : 0.4

                SableIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: cell.modelData.icon
                    size: 24 * row.u
                    color: cell.tint
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: cell.modelData.name
                    color: cell.tint
                    font.family: Theme.fontFamily
                    font.pixelSize: 12 * row.u
                }
            }
        }
    }
}
