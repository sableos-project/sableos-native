import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "ui/Sims.js" as Sims

// The SIMs, what each is used for, and mobile data.
RowsPage {
    id: page

    readonly property bool ready: Modem.available && Modem.simPresent
    readonly property bool modemMissing: Modem.firmwareMissing.indexOf("modem") >= 0
    readonly property var sims: ready ? Logic.simsOf(Modem) : []
    readonly property int count: sims.length
    readonly property bool twoSims: count > 1
    readonly property var dataSim: sims.find(s => s.slot === Modem.dataSim) || sims[0] || {}

    function nameOf(sim) {
        return Logic.simTitle(sim, Logic.cardOf(Modem.cards, sim.slot), false);
    }

    function simRow(sim) {
        const card = Logic.cardOf(Modem.cards, sim.slot);
        const number = !twoSims && OwnNumber.text !== "" ? OwnNumber.text : card.number ? Logic.phoneNumber(card.number) : "";
        const carrier = Logic.simTitle(Object.assign({}, sim, {
            name: ""
        }), card, false);
        const open = () => pageStack.push(Qt.resolvedUrl("SimPage.qml"), {
                slot: sim.slot
            });
        const state = sim.off ? qsTr("Off") : !sim.registered ? qsTr("No service") : Logic.knownType(sim) ? sim.networkType : "";
        const row = {
            id: "sim" + sim.slot,
            badge: String(sim.slot),
            color: Sims.color([sim], sim.slot, undefined),
            title: nameOf(sim),
            detail: [sim.name ? carrier : "", number, state].filter(t => t).join(", ")
        };
        return Object.assign(row, twoSims ? {
            on: !sim.off,
            open: open,
            act: () => page.turn(sim)
        } : {
            act: open
        });
    }

    // The SIM for data stays on.
    function turn(sim) {
        if (!sim.off && Modem.dataSim === sim.slot)
            Notices.show(qsTr("Mobile data uses this SIM. Choose the other one for data first."));
        else
            Modem.setSimOff(sim.slot, !sim.off);
    }

    function useRow(kind, icon, title, now) {
        const choices = sims.map(sim => ({
                    name: nameOf(sim),
                    on: sim.slot === now,
                    act: () => Modem.setSimFor(kind, sim.slot)
                })).concat(kind === "data" ? [] : [
            {
                name: qsTr("Ask every time"),
                on: now === 0,
                act: () => Modem.setSimFor(kind, 0)
            }
        ]);
        return {
            id: kind,
            section: qsTr("Use this SIM for"),
            icon: icon,
            title: title,
            value: (choices.find(c => c.on) || {}).name || "",
            choices: choices
        };
    }

    objectName: "mobilePage"
    title: qsTr("Mobile network")
    emptyTitle: modemMissing ? qsTr("No mobile network") : !Modem.available ? qsTr("No modem found") : qsTr("No SIM card")
    emptyText: modemMissing ? qsTr("This phone's modem software is missing") : !Modem.available ? qsTr("This device has no mobile modem, or it is switched off") : qsTr("Insert a SIM card to use the mobile network")
    rows: !ready ? [] : [Modem.firmwareMissing.indexOf("ims") >= 0 ? {
            id: "ims",
            icon: "alert",
            alert: true,
            note: true,
            title: qsTr("No texts and VoLTE calls"),
            detail: qsTr("This phone's modem software is missing.")
        } : null, ...sims.map(simRow), ...(twoSims ? [useRow("calls", "call", qsTr("Calls"), Modem.callsSim), useRow("texts", "message", qsTr("Texts"), Modem.textsSim), useRow("data", "world", qsTr("Mobile data"), Modem.dataSim)] : []),
        {
            id: "dataOn",
            section: qsTr("Mobile data"),
            icon: "swap",
            title: qsTr("Mobile data"),
            detail: Modem.dataFailed ? qsTr("Couldn't connect. Press to try again.") : qsTr("Internet away from Wi-Fi"),
            on: Modem.dataEnabled,
            act: () => Modem.dataEnabled ? Modem.disableData() : Modem.enableData()
        },
        {
            id: "roaming",
            section: qsTr("Mobile data"),
            icon: "airplane",
            title: qsTr("Data roaming"),
            detail: qsTr("Abroad, for example. May cost extra."),
            on: Modem.dataRoamingAllowed,
            act: () => Modem.setDataRoamingAllowed(!Modem.dataRoamingAllowed)
        },
        twoSims ? {
            id: "failover",
            section: qsTr("Mobile data"),
            icon: "repeat",
            title: qsTr("Use the other SIM without service"),
            detail: qsTr("After 15 seconds, unless it roams"),
            on: !!dataSim.failover,
            act: () => Modem.setSimFor("failover", page.dataSim.failover ? 0 : 1)
        } : null].filter(r => r)
    more: ready ? [
        {
            icon: "world",
            name: qsTr("Access point (APN)"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/ApnPage.qml"))
        },
        {
            icon: "picture",
            name: qsTr("Picture messages (MMS)"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/MmsPage.qml"))
        }
    ] : []

    onStatusChanged: if (status === PageStatus.Active && ready)
        Modem.loadCards()
    // A SIM put in while the page is open.
    onCountChanged: if (status === PageStatus.Active && ready)
        Modem.loadCards()
}
