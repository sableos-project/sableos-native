import QtQuick
import Sailfish.Silica

// Silica's glowing dot. Where it shows a choice, a filter of the Hub or a day
// of an alarm, a box with a check mark; elsewhere a plain dot.
SilicaItem {
    id: root

    property color color: Theme.lightPrimaryColor
    // Only what is chosen has one.
    property color backgroundColor: "transparent"
    property bool dimmed
    property real brightness: 1
    property real radius: 0.22
    property real falloffRadius: defaultFalloffRadius
    readonly property real defaultFalloffRadius: 0.16
    property real ratio: 1
    property real ring
    property bool dashed
    property real dashLength
    property real dashMargin
    property real dashOffset
    property bool cache

    readonly property bool chosen: backgroundColor.a > 0
    readonly property bool choice: chosen || dimmed || ring > 0

    width: Theme.itemSizeExtraSmall
    height: Theme.itemSizeExtraSmall

    Rectangle {
        id: box

        objectName: "sableCheck"
        visible: root.choice
        anchors.centerIn: parent
        width: Math.round(Theme.itemSizeExtraSmall * 0.36)
        height: width
        radius: Math.round(width / 8)
        color: root.chosen ? Theme.highlightColor : "transparent"
        border.width: root.chosen ? 0 : Math.max(1, Math.round(width / 11))
        border.color: root.highlighted ? Theme.highlightColor : Theme.secondaryColor

        // The check mark: a short and a long stroke with a corner between.
        Item {
            objectName: "sableCheckMark"
            visible: root.chosen
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -Math.round(box.width * 0.07)
            width: Math.round(box.width * 0.36)
            height: Math.round(box.width * 0.66)
            rotation: 45

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: Math.max(2, Math.round(box.width / 8))
                color: "black"
                antialiasing: true
            }
            Rectangle {
                anchors.right: parent.right
                width: Math.max(2, Math.round(box.width / 8))
                height: parent.height
                color: "black"
                antialiasing: true
            }
        }
    }
    Rectangle {
        objectName: "sableDot"
        visible: !root.choice
        anchors.centerIn: parent
        width: Math.round(Math.min(root.width, root.height) * 0.3)
        height: width
        radius: width / 2
        color: root.color
    }
}
