import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../sable/ui/Sims.js" as Sims

// What a SIM is called, and the color it shows in.
Dialog {
    id: dialog

    property alias name: nameField.text
    property int colorChosen: 0
    readonly property var colorNames: [qsTr("None"), qsTr("Blue"), qsTr("Amber"), qsTr("Green"), qsTr("Purple"), qsTr("Pink"), qsTr("Teal")]

    objectName: "simNameDialog"

    Column {
        width: parent.width

        DialogHeader {
            acceptText: qsTr("Save")
            title: qsTr("Name and color")
        }
        TextField {
            id: nameField

            objectName: "simNameField"
            width: parent.width
            label: qsTr("Name")
            placeholderText: qsTr("Name")
            description: qsTr("Stays with this SIM card, in either slot")
            maximumLength: 24
            focus: true
            EnterKey.iconSource: "image://theme/icon-m-enter-accept"
            EnterKey.onClicked: dialog.accept()
        }
        ComboBox {
            objectName: "simColorCombo"
            width: parent.width
            label: qsTr("Color")
            valueColor: Sims.COLORS[dialog.colorChosen] || Theme.highlightColor
            currentIndex: dialog.colorChosen
            menu: ContextMenu {
                Repeater {
                    model: dialog.colorNames

                    MenuItem {
                        required property string modelData
                        required property int index

                        text: modelData
                        onClicked: dialog.colorChosen = index
                    }
                }
            }
        }
    }
}
