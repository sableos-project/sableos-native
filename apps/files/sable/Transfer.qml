import QtQuick
import Sailfish.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// A copy or a move under way, with a way to stop it.
Rectangle {
    id: bar

    property real u: 1
    property var shelf

    objectName: "transfer"
    width: parent.width
    height: 44 * u
    visible: shelf.transfer.busy
    color: Look.raised

    Text {
        x: 16 * bar.u
        width: parent.width - 76 * bar.u
        y: 8 * bar.u
        text: bar.shelf.transfer.current
        elide: Text.ElideMiddle
        color: Look.ink
        font.family: Theme.fontFamily
        font.pixelSize: 15 * bar.u
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width * bar.shelf.transfer.progress
        height: 3 * bar.u
        color: Look.accent
    }
    MouseArea {
        objectName: "stopTransfer"
        anchors.right: parent.right
        width: 52 * bar.u
        height: parent.height
        onClicked: bar.shelf.transfer.cancel()
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Stop")
        Accessible.onPressAction: clicked(null)

        SableIcon {
            anchors.centerIn: parent
            name: "close"
            size: 20 * bar.u
        }
    }
}
