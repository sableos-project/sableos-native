pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

Page {
    id: page

    readonly property bool ready: Modem.available && Modem.simPresent
    readonly property bool modemMissing: Modem.firmwareMissing.indexOf("modem") >= 0
    readonly property var sims: ready ? Logic.simsOf(Modem) : []
    readonly property int count: sims.length
    readonly property bool twoSims: count > 1

    onStatusChanged: if (status === PageStatus.Active && ready)
        Modem.loadCards()
    // A SIM put in while the page is open.
    onCountChanged: if (status === PageStatus.Active && ready)
        Modem.loadCards()

    // Which SIM something goes by.
    component SimCombo: ComboBox {
        id: combo

        property string kind
        property int slot

        width: parent.width
        visible: page.twoSims
        Binding on currentIndex {
            value: combo.slot === 0 ? page.count : page.sims.findIndex(sim => sim.slot === combo.slot)
        }
        menu: ContextMenu {
            Repeater {
                model: page.twoSims ? page.sims : []

                MenuItem {
                    required property var modelData

                    text: Logic.simTitle(modelData, Logic.cardOf(Modem.cards, modelData.slot), true)
                    onClicked: Modem.setSimFor(combo.kind, modelData.slot)
                }
            }
            MenuItem {
                visible: combo.kind !== "data"
                text: qsTr("Ask every time")
                onClicked: Modem.setSimFor(combo.kind, 0)
            }
        }
    }


    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        trackpadSelects: true

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: qsTr("Mobile network")
            }
            Label {
                objectName: "imsMissing"
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * Theme.horizontalPageMargin
                bottomPadding: Theme.paddingLarge
                visible: page.ready && Modem.firmwareMissing.indexOf("ims") >= 0
                text: qsTr("Texts and VoLTE calls are unavailable: this phone's modem software is missing.")
                wrapMode: Text.Wrap
                color: Theme.highlightColor
            }
            Repeater {
                model: page.sims

                ListItem {
                    id: simEntry

                    required property var modelData
                    readonly property var card: Logic.cardOf(Modem.cards, modelData.slot)
                    readonly property string title: Logic.simTitle(modelData, card, page.twoSims)
                    readonly property string number: !page.twoSims && OwnNumber.text !== "" ? OwnNumber.text : card.number ? Logic.phoneNumber(card.number) : ""
                    readonly property string subtitle: (number !== "" ? [number] : []).concat(Logic.simStatus(modelData)).join(" · ")

                    objectName: "simEntry" + modelData.slot
                    contentHeight: Theme.itemSizeMedium
                    Accessible.name: title + ", " + subtitle
                    onClicked: pageStack.push(Qt.resolvedUrl("SimPage.qml"), {
                        slot: modelData.slot
                    })

                    HighlightImage {
                        id: simIcon

                        x: Theme.horizontalPageMargin
                        anchors.verticalCenter: parent.verticalCenter
                        source: "image://theme/icon-m-cellular"
                        highlighted: simEntry.highlighted
                    }
                    Column {
                        anchors {
                            left: simIcon.right
                            leftMargin: Theme.paddingMedium
                            right: parent.right
                            rightMargin: Theme.horizontalPageMargin
                            verticalCenter: parent.verticalCenter
                        }

                        Label {
                            width: parent.width
                            text: simEntry.title
                            truncationMode: TruncationMode.Fade
                            color: simEntry.highlighted ? Theme.highlightColor : Theme.primaryColor
                        }
                        Label {
                            width: parent.width
                            text: simEntry.subtitle
                            truncationMode: TruncationMode.Fade
                            font.pixelSize: Theme.fontSizeExtraSmall
                            color: simEntry.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                        }
                    }
                }
            }
            TextSwitch {
                objectName: "dataSwitch"
                visible: page.ready
                text: qsTr("Mobile data")
                description: Modem.dataFailed ? qsTr("Couldn't connect. Tap to try again.") : qsTr("Use the mobile network for internet")
                automaticCheck: false
                checked: Modem.dataEnabled
                onClicked: Modem.dataEnabled ? Modem.disableData() : Modem.enableData()
            }
            TextSwitch {
                objectName: "roamingSwitch"
                visible: page.ready
                text: qsTr("Data roaming")
                description: qsTr("Use mobile data on other operators' networks, such as abroad. Charges may apply.")
                automaticCheck: false
                checked: Modem.dataRoamingAllowed
                onClicked: Modem.setDataRoamingAllowed(!Modem.dataRoamingAllowed)
            }
            SimCombo {
                objectName: "callsSimCombo"
                kind: "calls"
                slot: Modem.callsSim
                label: qsTr("SIM for calls")
            }
            SimCombo {
                objectName: "textsSimCombo"
                kind: "texts"
                slot: Modem.textsSim
                label: qsTr("SIM for texts")
                description: qsTr("A chat then stays with the SIM it last used. The button beside the text picks another.")
            }
            SimCombo {
                objectName: "dataSimCombo"
                kind: "data"
                slot: Modem.dataSim
                label: qsTr("SIM for mobile data")
            }
        }

        ViewPlaceholder {
            objectName: "placeholder"
            enabled: !page.ready
            text: page.modemMissing ? qsTr("No mobile network") : !Modem.available ? qsTr("No modem found") : qsTr("No SIM card")
            hintText: page.modemMissing ? qsTr("This phone's modem software is missing") : !Modem.available ? qsTr("This device has no mobile modem, or it is switched off") : qsTr("Insert a SIM card to use the mobile network")
        }

        VerticalScrollDecorator {}
    }
}
