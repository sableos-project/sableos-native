import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "ui/Sims.js" as Sims

// The SIMs and what each is used for. What is set for one SIM is on its own
// page (SimPage.qml), mobile data and roaming too.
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
        const data = twoSims && !sim.off && Logic.hasData(Modem, sim.slot) ? qsTr("Mobile data") : "";
        const row = {
            id: "sim" + sim.slot,
            section: twoSims ? qsTr("SIM cards") : "",
            badge: String(sim.slot),
            color: Sims.color([sim], sim.slot, undefined),
            title: nameOf(sim),
            detail: [sim.name ? carrier : "", number, Logic.simState(sim, Network.airplaneModeEnabled), data].filter(t => t).join(", ")
        };
        return Object.assign(row, twoSims ? {
            on: !sim.off,
            open: open,
            act: () => page.turn(sim)
        } : {
            act: open
        });
    }

    function tell(problem) {
        if (problem !== "")
            Notices.show(problem);
    }

    function turn(sim) {
        tell(Logic.setSimOn(Modem, sim, !!sim.off));
    }

    // Mobile data goes by one SIM or by none.
    function dataRow() {
        const choices = sims.map(sim => ({
                    name: nameOf(sim),
                    on: Logic.hasData(Modem, sim.slot),
                    act: () => page.tell(Logic.setData(Modem, sim, true))
                })).concat([
            {
                name: qsTr("Off"),
                on: !Modem.dataEnabled,
                act: () => Modem.disableData()
            }
        ]);
        return {
            id: "data",
            section: qsTr("Use this SIM for"),
            icon: "world",
            title: qsTr("Mobile data"),
            detail: Modem.dataFailed ? qsTr("Couldn't connect") : "",
            value: (choices.find(c => c.on) || {}).name || "",
            choices: choices
        };
    }

    function useRow(kind, icon, title, now) {
        const choices = sims.map(sim => ({
                    name: nameOf(sim),
                    on: sim.slot === now,
                    act: () => Modem.setSimFor(kind, sim.slot)
                })).concat([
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
        } : null, Network.airplaneModeEnabled ? {
            id: "airplane",
            icon: "airplane",
            note: true,
            title: qsTr("Airplane mode is on"),
            detail: sims.some(s => s.hasWays) ? qsTr("The mobile network is off. SIMs with Wi-Fi calling switched on still take calls and texts over Wi-Fi.") : qsTr("The mobile network is off: no calls, texts or mobile data.")
        } : null, ...sims.map(simRow), ...(twoSims ? [useRow("calls", "call", qsTr("Calls"), Modem.callsSim), useRow("texts", "message", qsTr("Texts"), Modem.textsSim), dataRow()] : []), !twoSims ? {
            id: "dataOn",
            section: qsTr("Mobile data"),
            icon: "swap",
            title: qsTr("Mobile data"),
            detail: Modem.dataFailed ? qsTr("Couldn't connect. Press to try again.") : qsTr("Internet away from Wi-Fi"),
            on: Modem.dataEnabled,
            act: () => page.tell(Logic.setData(Modem, page.sims[0], !Modem.dataEnabled))
        } : null, !twoSims ? {
            id: "roaming",
            section: qsTr("Mobile data"),
            icon: "airplane",
            title: qsTr("Data roaming"),
            detail: qsTr("Abroad, for example. May cost extra."),
            on: Modem.dataRoamingAllowed,
            act: () => Modem.setDataRoamingAllowed(!Modem.dataRoamingAllowed)
        } : null, twoSims ? {
            id: "failover",
            section: qsTr("Without service"),
            icon: "repeat",
            title: qsTr("Move mobile data to the other SIM"),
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
