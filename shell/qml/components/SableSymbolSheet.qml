pragma ComponentBehavior: Bound

import MarathonOS.Shell 1.0
import QtQuick

// Physical TenSeven symbol rows. A tap changes only the current text field;
// none of these controls takes keyboard focus from the app.
Rectangle {
    id: sheet

    property var compositor
    readonly property var rows: compositor && typeof compositor.sableSymbolRows === "function" ? compositor.sableSymbolRows() : []
    readonly property real u: Constants.scaleFactor

    visible: compositor !== null && compositor !== undefined && compositor.sableSymbolsVisible === true
    height: content.implicitHeight + 16 * u
    color: Qt.rgba(0.09, 0.10, 0.12, 0.98)
    radius: 9 * u
    border.color: "#494d55"

    Column {
        id: content

        width: sheet.width - 16 * sheet.u
        anchors.centerIn: parent
        spacing: 4 * sheet.u

        Item {
            width: parent.width
            height: 32 * sheet.u
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Symbols · Space: emoji")
                font.pixelSize: 14 * sheet.u
                color: "#ffffff"
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("Close")
                color: "#c5dcff"
                font.pixelSize: 14 * sheet.u
                MouseArea {
                    anchors.fill: parent
                    onClicked: sheet.compositor.closeSableSymbols()
                }
            }
        }
        Repeater {
            model: sheet.rows
            Row {
                id: symbolRow

                required property var modelData
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 2 * sheet.u
                Repeater {
                    model: symbolRow.modelData
                    Rectangle {
                        id: symbolKey

                        required property var modelData
                        width: (content.width - 18 * sheet.u) / 10
                        height: 39 * sheet.u
                        radius: 4 * sheet.u
                        color: tap.pressed ? "#535e73" : "#252a33"
                        Accessible.role: Accessible.Button
                        Accessible.name: modelData.label + " " + modelData.text
                        Accessible.onPressAction: sheet.compositor.selectSableSymbol(modelData.code)
                        Text {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.margins: 3 * sheet.u
                            text: symbolKey.modelData.label
                            font.pixelSize: 10 * sheet.u
                            color: "#b9c2d0"
                        }
                        Text {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: 5 * sheet.u
                            text: symbolKey.modelData.text
                            font.pixelSize: 20 * sheet.u
                            color: "#ffffff"
                        }
                        MouseArea {
                            id: tap

                            anchors.fill: parent
                            onClicked: sheet.compositor.selectSableSymbol(symbolKey.modelData.code)
                        }
                    }
                }
            }
        }
    }
}
