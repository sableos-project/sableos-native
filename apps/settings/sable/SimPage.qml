import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "ui/Sims.js" as Sims

// One SIM: its number, network and what is set for it.
RowsPage {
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

    function editName() {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/SimNameDialog.qml"), {
            name: sim.name || "",
            colorChosen: sim.color || 0
        });
        dialog.accepted.connect(() => Modem.setSimLabel(page.slot, dialog.name.trim(), dialog.colorChosen));
    }

    function editNumber() {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/OwnNumberDialog.qml"), {
            number: number,
            onSim: !twoSims
        });
        dialog.accepted.connect(() => page.twoSims ? Modem.setNumber(page.slot, dialog.number.trim()) : OwnNumber.save(dialog.number.trim()));
    }

    function fact(id, section, title, value) {
        return {
            id: id,
            section: section,
            title: title,
            value: value
        };
    }

    objectName: "simPage"
    title: Logic.simTitle(sim, card, twoSims)
    rows: [twoSims ? {
            id: "name",
            badge: String(slot),
            color: Sims.color([sim], slot, undefined),
            title: qsTr("Name and color"),
            detail: sim.name || qsTr("Such as Personal or Work"),
            act: () => page.editName()
        } : null, twoSims ? {
            id: "use",
            icon: "power",
            title: qsTr("Use this SIM"),
            detail: Modem.dataSim === slot ? qsTr("Mobile data uses it, so it stays on") : qsTr("Off: no calls or texts, and its modem rests"),
            on: !sim.off,
            busy: Modem.dataSim === slot,
            act: () => Modem.setSimOff(page.slot, !page.sim.off)
        } : null, twoSims && card.iccid && (Modem.dataSim !== slot || sim.days) ? {
            id: "hours",
            icon: "clock",
            title: qsTr("Only at some hours"),
            detail: Logic.simHours(sim, m => Format.formatDate(Logic.timeOfDay(m), Formatter.TimeValue)) || qsTr("Such as a work SIM on weekdays"),
            act: () => pageStack.push(Qt.resolvedUrl("SimHoursPage.qml"), {
                    slot: page.slot
                })
        } : null, twoSims ? {
            id: "tone",
            icon: "bell",
            title: qsTr("Ringtone"),
            detail: sim.ringtone ? Settings.formatSoundName(sim.ringtone) : qsTr("The phone's ringtone"),
            act: () => pageStack.push(Qt.resolvedUrl("TonesPage.qml"), {
                    simSlot: page.slot,
                    simTone: page.sim.ringtone || ""
                })
        } : null, twoSims ? {
            id: "textTone",
            icon: "message",
            title: qsTr("Sound for texts"),
            detail: sim.textTone ? Settings.formatSoundName(sim.textTone) : qsTr("The phone's sound"),
            act: () => pageStack.push(Qt.resolvedUrl("TonesPage.qml"), {
                    soundType: "notification",
                    simSlot: page.slot,
                    simTone: page.sim.textTone || ""
                })
        } : null,
        {
            id: "number",
            icon: "keypad",
            title: qsTr("My number"),
            detail: !twoSims && OwnNumber.text !== "" ? OwnNumber.text : number !== "" ? Logic.phoneNumber(number) : qsTr("Not known. Press to add it."),
            act: () => page.editNumber()
        },
        sim.modes.length > 1 ? {
            id: "mode",
            icon: "signal",
            title: qsTr("Network mode"),
            value: Logic.networkModeTitle(sim.allowed),
            choices: sim.modes.map(mode => ({
                        name: Logic.networkModeTitle(mode),
                        on: mode === sim.allowed,
                        act: () => Modem.setSimModes(page.slot, mode)
                    }))
        } : null, card.iccid ? {
            id: "home",
            icon: "home",
            title: qsTr("Home network only"),
            detail: qsTr("Never roams, not even for calls and texts. Emergency calls still work."),
            on: !!sim.homeOnly,
            act: () => Modem.setSimHome(page.slot, !page.sim.homeOnly)
        } : null, sim.hasWays && card.iccid ? {
            id: "wifiCalling",
            icon: "wifi",
            title: qsTr("Wi-Fi calling"),
            detail: qsTr("Without a signal, and in flight mode, calls and texts go over Wi-Fi. Emergency calls use the mobile network."),
            on: !!sim.wifiCalling,
            act: () => Modem.setSimWay(page.slot, "wifi", !page.sim.wifiCalling)
        } : null, sim.hasWays && card.iccid && twoSims ? {
            id: "otherCalling",
            icon: "signal",
            title: qsTr("Calls over the other SIM's data"),
            detail: qsTr("Without a signal or Wi-Fi, calls and texts go over the other SIM's mobile data. That SIM's plan pays for it."),
            on: !!sim.otherCalling,
            act: () => Modem.setSimWay(page.slot, "sim", !page.sim.otherCalling)
        } : null, forData ? {
            id: "apn",
            icon: "world",
            title: qsTr("Access point (APN)"),
            detail: Modem.customApn !== "" ? Modem.customApn : Modem.apn !== "" ? qsTr("%1 (automatic)").arg(Modem.apn) : qsTr("Automatic"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/ApnPage.qml"))
        } : null, forData ? {
            id: "mms",
            icon: "picture",
            title: qsTr("Picture messages (MMS)"),
            detail: !MmsSettings.available ? qsTr("Not available") : Logic.mmsValue(MmsSettings.apn) !== "" ? Logic.mmsValue(MmsSettings.apn) : qsTr("Not set"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/MmsPage.qml"))
        } : null, !forData ? {
            id: "elsewhere",
            icon: "info",
            note: true,
            title: qsTr("Access point and MMS"),
            detail: qsTr("Set for this SIM by themselves when mobile data uses it.")
        } : null, fact("operator", qsTr("Status"), qsTr("Network"), sim.registered && sim.operator !== "" ? sim.operator : qsTr("No service")), sim.way ? fact("way", qsTr("Status"), qsTr("Calls and texts"), Logic.wayOf(sim)) : null, sim.registered && Logic.knownType(sim) ? fact("type", qsTr("Status"), qsTr("Type"), sim.networkType) : null, sim.registered ? fact("signal", qsTr("Status"), qsTr("Signal"), Logic.signalQuality(sim.strength)) : null, sim.registered ? fact("roaming", qsTr("Status"), qsTr("Roaming"), sim.roaming ? qsTr("Roaming") : qsTr("Home network")) : null, card.iccid ? {
            id: "iccid",
            section: qsTr("Identity"),
            title: qsTr("SIM card (ICCID)"),
            detail: card.iccid
        } : null, card.imei ? {
            id: "imei",
            section: qsTr("Identity"),
            title: qsTr("IMEI"),
            detail: card.imei
        } : null].filter(r => r)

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
}
