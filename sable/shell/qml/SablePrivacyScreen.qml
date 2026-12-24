import MarathonOS.Shell
import QtQuick

// A dark sheet over everything but one band, against eyes beside the screen
// (Alt+Shift+P). Nothing under it notices: touches and keys go through. The
// band is dragged by its grip.
Item {
    id: shade

    property bool on: false
    property bool locked: false
    readonly property real band: SableLook.dp(150)
    // The band's top; it starts in the upper middle, where an app's text is.
    property real at: height * 0.3

    readonly property real _at: Math.max(0, Math.min(height - band, at))

    visible: on && !locked

    Rectangle {
        objectName: "above"
        width: parent.width
        height: shade._at
        color: SableLook.black
        opacity: 0.93
    }
    Rectangle {
        objectName: "below"
        y: shade._at + shade.band
        width: parent.width
        height: parent.height - y
        color: SableLook.black
        opacity: 0.93
    }
    Rectangle {
        objectName: "grip"
        anchors.right: parent.right
        y: shade._at + shade.band
        width: SableLook.dp(56)
        height: SableLook.dp(24)
        color: SableLook.raised

        GlyphIcon {
            anchors.centerIn: parent
            name: "arrows-down-up"
            size: SableLook.dp(18)
            color: SableLook.accent
        }
        MouseArea {
            property real grabbed

            anchors.fill: parent
            anchors.margins: -SableLook.dp(10)
            preventStealing: true
            onPressed: mouse => grabbed = mapToItem(shade, 0, mouse.y).y - shade._at
            onPositionChanged: mouse => shade.at = Math.max(0, Math.min(shade.height - shade.band - parent.height, mapToItem(shade, 0, mouse.y).y - grabbed))
            Accessible.role: Accessible.Slider
            Accessible.name: qsTr("Move the clear band")
        }
    }
}
