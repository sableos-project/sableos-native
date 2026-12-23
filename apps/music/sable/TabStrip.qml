pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// The pages' names in a row, the current one underlined. Longer than the
// screen, it scrolls, keeping the current one in view.
ListView {
    id: strip

    property real u: 1
    property var tabs: [] // [{ id, name }]
    property string current

    signal picked(string id)

    height: 32 * u
    orientation: ListView.Horizontal
    boundsBehavior: Flickable.StopAtBounds
    interactive: contentWidth > width
    clip: true
    model: tabs
    currentIndex: tabs.findIndex(t => t.id === current)
    highlightFollowsCurrentItem: false
    keyNavigationEnabled: false
    onCurrentIndexChanged: Qt.callLater(() => positionViewAtIndex(currentIndex, ListView.Contain))
    leftMargin: 6 * u
    rightMargin: 6 * u

    delegate: MouseArea {
        id: tab

        required property var modelData
        readonly property bool on: modelData.id === strip.current

        objectName: "tab-" + modelData.id
        width: name.implicitWidth + 14 * strip.u
        height: strip.height
        onClicked: strip.picked(modelData.id)
        Accessible.role: Accessible.PageTab
        Accessible.name: modelData.name
        Accessible.selected: on
        Accessible.onPressAction: clicked(null)

        Text {
            id: name

            anchors.centerIn: parent
            text: tab.modelData.name
            color: tab.on ? Look.ink : Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 15 * strip.u
            font.weight: tab.on ? Font.DemiBold : Font.Normal
        }
        Rectangle {
            anchors.bottom: parent.bottom
            x: 7 * strip.u
            width: parent.width - 2 * x
            height: 3 * strip.u
            color: Look.accent
            visible: tab.on
        }
    }

    Rectangle {
        parent: strip
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Look.line
        z: -1
    }
}
