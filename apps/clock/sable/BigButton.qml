import QtQuick
import Sailfish.Silica 1.0
import "ui/Look.js" as Look

// One of the wide buttons under a timer or a stopwatch.
Rectangle {
    id: button

    property real u: 1
    property string text
    property bool main: false

    signal clicked

    width: 132 * u
    height: 44 * u
    radius: 4 * u
    opacity: enabled ? 1 : 0.4
    color: press.pressed ? Look.outline : main ? Look.accent : Look.raised
    border.width: main ? 0 : 1
    border.color: Look.outline
    Accessible.role: Accessible.Button
    Accessible.name: text
    Accessible.onPressAction: clicked()

    Text {
        anchors.centerIn: parent
        text: button.text
        color: button.main ? Look.black : Look.ink
        font.family: Theme.fontFamily
        font.pixelSize: 17 * button.u
    }
    MouseArea {
        id: press

        anchors.fill: parent
        onClicked: button.clicked()
    }
}
