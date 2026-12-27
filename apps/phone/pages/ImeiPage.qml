pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica
import Marathon.Platform 1.0

// *#06#: the IMEI of each SIM slot.
Page {
    id: root

    readonly property var known: Telephony.cards.filter(c => c.imei)

    objectName: "imeiPage"
    Component.onCompleted: Telephony.loadCards()

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: qsTr("IMEI")
            }
            Repeater {
                model: root.known

                Column {
                    id: slot

                    required property var modelData

                    x: Theme.horizontalPageMargin
                    width: root.width - 2 * x
                    bottomPadding: Theme.paddingLarge

                    Label {
                        width: parent.width
                        visible: root.known.length > 1
                        text: qsTr("SIM %1").arg(slot.modelData.slot)
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.secondaryHighlightColor
                    }
                    Label {
                        objectName: "imei" + slot.modelData.slot
                        width: parent.width
                        text: slot.modelData.imei
                        font.pixelSize: Theme.fontSizeExtraLarge
                        color: Theme.highlightColor
                        Accessible.name: text.split("").join(" ")
                    }
                }
            }
        }

        ViewPlaceholder {
            enabled: root.known.length === 0
            text: qsTr("No IMEI found")
            hintText: qsTr("The mobile modem is off or didn't answer")
        }
    }
}
