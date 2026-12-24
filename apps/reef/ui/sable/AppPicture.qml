import QtQuick
import Sailfish.Silica 1.0
import "../components/Texts.js" as Texts
import "ui/Look.js" as Look

// An app's icon, or its first letter until it is there.
Item {
    id: icon

    property string path
    property string title

    height: width

    Rectangle {
        anchors.fill: parent
        radius: width / 6
        color: Look.raised
        border.width: 1
        border.color: Look.outline
        visible: image.status !== Image.Ready

        Text {
            anchors.centerIn: parent
            text: icon.title.charAt(0).toUpperCase()
            textFormat: Text.PlainText
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: icon.width * 0.5
            font.weight: Font.Light
        }
    }
    Image {
        id: image

        anchors.fill: parent
        source: Texts.imageUrl(icon.path)
        sourceSize: Qt.size(width, height)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
    }
}
