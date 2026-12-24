pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// The kinds of a list, side by side; the one shown is underlined.
Row {
    id: tabs

    property real u: 1
    property var names: [] // [{ id, name }]
    property string current

    signal picked(string id)

    height: 36 * u

    Repeater {
        model: tabs.names

        MouseArea {
            id: tab

            required property var modelData
            readonly property bool on: tabs.current === modelData.id

            objectName: "tab-" + modelData.id
            width: tabs.width / tabs.names.length
            height: tabs.height
            onClicked: tabs.picked(modelData.id)
            Accessible.role: Accessible.PageTab
            Accessible.name: modelData.name
            Accessible.selected: on
            Accessible.onPressAction: clicked(null)

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Look.line
            }
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 2 * tabs.u
                color: Look.accent
                visible: tab.on
            }
            Text {
                anchors.centerIn: parent
                text: tab.modelData.name
                color: tab.on || tab.pressed ? Look.ink : Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * tabs.u
                font.weight: tab.on ? Font.DemiBold : Font.Normal
            }
        }
    }
}
