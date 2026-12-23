import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A page's title, with a short note or an icon to press at its right.
Rectangle {
    id: bar

    property real u: 1
    property string title
    property string note
    property string icon
    property string iconName

    signal iconClicked

    height: 46 * u
    color: Look.black

    Text {
        objectName: "pageTitle"
        x: 16 * bar.u
        width: parent.width - x - end.width - 28 * bar.u
        anchors.verticalCenter: parent.verticalCenter
        text: bar.title
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Look.ink
        font.family: Theme.fontFamily
        font.pixelSize: 21 * bar.u
        Accessible.role: Accessible.Heading
    }
    Row {
        id: end

        anchors {
            right: parent.right
            rightMargin: 16 * bar.u
            verticalCenter: parent.verticalCenter
        }

        Text {
            objectName: "pageNote"
            anchors.verticalCenter: parent.verticalCenter
            visible: text !== ""
            text: bar.note
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 14 * bar.u
        }
        MouseArea {
            objectName: "titleIcon"
            visible: bar.icon !== ""
            width: 40 * bar.u
            height: 44 * bar.u
            onClicked: bar.iconClicked()
            Accessible.role: Accessible.Button
            Accessible.name: bar.iconName
            Accessible.onPressAction: clicked(null)

            SableIcon {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                name: bar.icon
                size: 23 * bar.u
            }
        }
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Look.line
    }
}
