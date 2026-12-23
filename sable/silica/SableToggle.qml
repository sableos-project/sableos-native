import QtQuick
import Sailfish.Silica 1.0

// The switch itself: filled in the accent when on, an outline when off.
Item {
    id: toggle

    property bool on
    property bool busy
    property bool down
    property color accent: Theme.highlightColor
    readonly property real edge: Math.max(1, Math.round(height / 15))

    objectName: "sableToggle"
    width: Math.round(height * 1.85)
    height: Math.round(Theme.itemSizeExtraSmall * 0.42)

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: toggle.on ? toggle.accent : "transparent"
        border.width: toggle.on ? 0 : toggle.edge
        border.color: toggle.down ? toggle.accent : Theme.secondaryColor
    }
    Rectangle {
        x: toggle.on ? toggle.width - width - (toggle.height - height) / 2 : (toggle.height - height) / 2
        anchors.verticalCenter: parent.verticalCenter
        width: Math.round(toggle.height * 0.64)
        height: width
        radius: width / 2
        color: toggle.on ? "black" : Theme.secondaryColor

        Behavior on x {
            NumberAnimation {
                duration: Theme.reduceMotion ? 0 : 120
            }
        }
        // The change waits for its answer.
        SequentialAnimation on opacity {
            running: toggle.busy && Qt.application.active && !Theme.reduceMotion
            loops: Animation.Infinite
            alwaysRunToEnd: true

            NumberAnimation {
                to: 0.3
                duration: 450
            }
            NumberAnimation {
                to: 1
                duration: 450
            }
        }
    }
}
