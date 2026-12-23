pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// The signs the keyboard lacks, in rows of four; the last of each is raised.
Grid {
    id: grid

    property real u: 1
    property var signs: [] // [{ sign, text, icon, letter, name }]

    signal typed(string sign)
    signal held(string sign)

    columns: 4

    Repeater {
        model: grid.signs

        Rectangle {
            id: key

            required property var modelData
            required property int index

            objectName: "key-" + modelData.sign
            width: grid.width / 4
            height: 48 * grid.u
            color: press.pressed ? Look.accent : index % 4 === 3 ? Look.raised : Look.black
            Accessible.role: Accessible.Button
            Accessible.name: modelData.name || modelData.text || modelData.sign
            Accessible.onPressAction: grid.typed(modelData.sign)

            Rectangle {
                width: parent.width
                height: 1
                color: Look.line
            }
            Rectangle {
                width: 1
                height: parent.height
                visible: key.index % 4 > 0
                color: Look.line
            }
            Text {
                anchors.centerIn: parent
                visible: !key.modelData.icon
                text: key.modelData.text || key.modelData.sign
                color: press.pressed ? Look.black : Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 20 * grid.u
                font.weight: Font.Light
            }
            SableIcon {
                anchors.centerIn: parent
                visible: name !== ""
                name: key.modelData.icon || ""
                size: 24 * grid.u
                color: press.pressed ? Look.black : Look.ink
            }
            // The letter that types it.
            Text {
                anchors {
                    right: parent.right
                    rightMargin: 6 * grid.u
                    top: parent.top
                    topMargin: 3 * grid.u
                }
                text: key.modelData.letter || ""
                color: press.pressed ? Look.black : Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 11 * grid.u
            }
            MouseArea {
                id: press

                anchors.fill: parent
                onClicked: grid.typed(key.modelData.sign)
                onPressAndHold: grid.held(key.modelData.sign)
            }
        }
    }
}
