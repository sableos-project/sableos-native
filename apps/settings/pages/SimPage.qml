pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

// One SIM: its number, network and what is set for it.
Page {
    id: page

    property int slot: 1
    readonly property var sims: Logic.simsOf(Modem)
    readonly property bool twoSims: sims.length > 1
    // The SIM, or one without service while it is out of the phone.
    readonly property var sim: sims.find(s => s.slot === page.slot) || Logic.noSim(page.slot)
    readonly property var card: Logic.cardOf(Modem.cards, slot)
    // The access point and MMS are those of the SIM that mobile data goes by.
    readonly property bool forData: !twoSims || Modem.dataSim === slot
    readonly property bool connected: Modem.dataConnected

    // The only SIM's number is written to it too, by telephonyd.
    readonly property string number: !twoSims && OwnNumber.number !== "" ? OwnNumber.number : card.number || ""

    function editNumber() {
        const dialog = pageStack.push(Qt.resolvedUrl("OwnNumberDialog.qml"), {
            number: number,
            onSim: !twoSims
        });
        dialog.accepted.connect(() => page.twoSims ? Modem.setNumber(page.slot, dialog.number.trim()) : OwnNumber.save(dialog.number.trim()));
    }

    objectName: "simPage"
    onStatusChanged: if (status === PageStatus.Active) {
        Modem.loadCards();
        Modem.loadApn();
        MmsSettings.refresh();
    }
    onConnectedChanged: Modem.loadApn()

    Connections {
        target: OwnNumber

        function onSaved(kept) {
            Notices.show(kept === "sim" ? qsTr("Number saved on the SIM") : kept === "phone" ? qsTr("Number saved on this phone. The SIM wouldn't store it.") : qsTr("Number removed"));
        }
        function onFailed(error) {
            Notices.show(qsTr("Couldn't save the number: %1").arg(error));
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
                title: Logic.simTitle(page.sim, page.card, page.twoSims)
            }
            ListItem {
                id: numberEntry

                readonly property string subtitle: !page.twoSims && OwnNumber.text !== "" ? OwnNumber.text : page.number !== "" ? Logic.phoneNumber(page.number) : qsTr("Not known. Tap to add it.")

                objectName: "numberEntry"
                contentHeight: Theme.itemSizeMedium
                Accessible.name: qsTr("My number") + ", " + subtitle
                onClicked: page.editNumber()

                Column {
                    x: Theme.horizontalPageMargin
                    width: parent.width - 2 * Theme.horizontalPageMargin
                    anchors.verticalCenter: parent.verticalCenter

                    Label {
                        width: parent.width
                        text: qsTr("My number")
                        color: numberEntry.highlighted ? Theme.highlightColor : Theme.primaryColor
                    }
                    Label {
                        width: parent.width
                        text: numberEntry.subtitle
                        truncationMode: TruncationMode.Fade
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: numberEntry.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                    }
                }
            }
            ComboBox {
                objectName: "modeCombo"
                width: parent.width
                visible: page.sim.modes.length > 1
                label: qsTr("Network mode")
                Binding on currentIndex {
                    value: page.sim.modes.indexOf(page.sim.allowed)
                }
                menu: ContextMenu {
                    Repeater {
                        model: page.sim.modes

                        MenuItem {
                            required property int modelData

                            text: Logic.networkModeTitle(modelData)
                            onClicked: Modem.setSimModes(page.slot, modelData)
                        }
                    }
                }
            }
            ListItem {
                id: apnEntry

                readonly property string subtitle: Modem.customApn !== "" ? Modem.customApn : Modem.apn !== "" ? qsTr("%1 (automatic)").arg(Modem.apn) : qsTr("Automatic")

                objectName: "apnEntry"
                visible: page.forData
                contentHeight: Theme.itemSizeMedium
                Accessible.name: qsTr("Access point (APN)") + ", " + subtitle
                onClicked: pageStack.push(Qt.resolvedUrl("ApnPage.qml"))

                Column {
                    x: Theme.horizontalPageMargin
                    width: parent.width - 2 * Theme.horizontalPageMargin
                    anchors.verticalCenter: parent.verticalCenter

                    Label {
                        width: parent.width
                        text: qsTr("Access point (APN)")
                        color: apnEntry.highlighted ? Theme.highlightColor : Theme.primaryColor
                    }
                    Label {
                        width: parent.width
                        text: apnEntry.subtitle
                        truncationMode: TruncationMode.Fade
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: apnEntry.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                    }
                }
            }
            ListItem {
                id: mmsEntry

                readonly property string subtitle: !MmsSettings.available ? qsTr("Not available") : Logic.mmsValue(MmsSettings.apn) !== "" ? Logic.mmsValue(MmsSettings.apn) : qsTr("Not set")

                objectName: "mmsEntry"
                visible: page.forData
                contentHeight: Theme.itemSizeMedium
                Accessible.name: qsTr("MMS") + ", " + subtitle
                onClicked: pageStack.push(Qt.resolvedUrl("MmsPage.qml"))

                Column {
                    x: Theme.horizontalPageMargin
                    width: parent.width - 2 * Theme.horizontalPageMargin
                    anchors.verticalCenter: parent.verticalCenter

                    Label {
                        width: parent.width
                        text: qsTr("MMS")
                        color: mmsEntry.highlighted ? Theme.highlightColor : Theme.primaryColor
                    }
                    Label {
                        width: parent.width
                        text: mmsEntry.subtitle
                        truncationMode: TruncationMode.Fade
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: mmsEntry.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                    }
                }
            }
            Label {
                objectName: "dataElsewhere"
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * Theme.horizontalPageMargin
                topPadding: Theme.paddingMedium
                bottomPadding: Theme.paddingMedium
                visible: !page.forData
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: qsTr("The access point and MMS are set for this SIM automatically when mobile data uses it.")
            }

            SectionHeader {
                text: qsTr("Status")
            }
            DetailItem {
                objectName: "operatorItem"
                label: qsTr("Network")
                value: page.sim.registered && page.sim.operator !== "" ? page.sim.operator : qsTr("No service")
            }
            DetailItem {
                objectName: "networkItem"
                visible: page.sim.registered && Logic.knownType(page.sim)
                label: qsTr("Type")
                value: page.sim.networkType
            }
            DetailItem {
                objectName: "signalItem"
                visible: page.sim.registered
                label: qsTr("Signal")
                value: Logic.signalQuality(page.sim.strength)
            }
            DetailItem {
                objectName: "roamingItem"
                visible: page.sim.registered
                label: qsTr("Roaming")
                value: page.sim.roaming ? qsTr("Roaming") : qsTr("Home network")
            }

            SectionHeader {
                text: qsTr("Identity")
                visible: !!page.card.iccid || !!page.card.imei
            }
            DetailItem {
                objectName: "iccidItem"
                visible: !!page.card.iccid
                label: qsTr("SIM card (ICCID)")
                value: page.card.iccid || ""
            }
            DetailItem {
                objectName: "imeiItem"
                visible: !!page.card.imei
                label: qsTr("IMEI")
                value: page.card.imei || ""
            }
        }

        VerticalScrollDecorator {}
    }
}
