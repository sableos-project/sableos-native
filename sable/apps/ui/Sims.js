.pragma library

// The phone's SIMs as Phone and Messages name and offer them. `sims` is
// Telephony.sims; slot 0 stands for "ask every time".

// The colors a SIM is given, by number; 0 is none.
const COLORS = ["", "#2E9BD6", "#E8A33D", "#3DBB6F", "#B376E0", "#E0607A", "#4FC3C9"];

// The color of the SIM in `slot`, `otherwise` with none given.
function color(sims, slot, otherwise) {
    const sim = sims.find(s => s.slot === slot);
    return sim && COLORS[sim.color] ? COLORS[sim.color] : otherwise;
}

// What the SIM is called where there is little room: "Work", else "SIM 2".
function tag(sims, slot) {
    const sim = sims.find(s => s.slot === slot);
    return sim && sim.name ? sim.name : qsTr("SIM %1").arg(slot);
}

// The name it was given, else "SIM 2 · T-Mobile"; the operator is left out
// while only its number is known.
function name(sims, slot) {
    const sim = sims.find(s => s.slot === slot);
    if (sim && sim.name)
        return sim.name;
    const short = qsTr("SIM %1").arg(slot);
    return sim && sim.operator && !/^[0-9]+$/.test(sim.operator) ? short + " · " + sim.operator : short;
}

// A menu's lines, one for each SIM.
function lines(sims, icon, act) {
    return sims.map(s => ({
        icon: icon,
        name: name(sims, s.slot),
        act: () => act(s.slot)
    }));
}

// The lines that set which SIM something goes by, the one it is now marked.
function defaults(sims, icon, now, act) {
    return lines(sims, icon, act).concat([{
        icon: "menu",
        name: qsTr("Ask every time"),
        act: () => act(0)
    }]).map((line, i) => Object.assign(line, {
        key: (i < sims.length ? sims[i].slot : 0) === now ? qsTr("Now") : ""
    }));
}

// Whether the SIM in `slot`, or the only one, takes calls and texts now, by
// its `service` (sable/docs/SIMS.md). A picture message needs the mobile
// network itself.
function reaches(sims, slot, picture) {
    const sim = sims.length === 1 ? sims[0] : sims.find(s => s.slot === slot);
    if (!sim || sim.service === undefined)
        return true;
    return picture ? !!sim.registered : ["mobile", "wifi", "sim"].includes(sim.service);
}

// Whether the SIM in `slot` has no service while the other has: then `menu`
// offers that one, and `act` is called with it once it is picked. Never the
// other by itself, as people know it by another number.
function offerOther(sims, slot, picture, menu, icon, act) {
    const spare = other(sims, slot);
    if (!menu || reaches(sims, slot, picture) || spare === slot || !reaches(sims, spare, picture))
        return false;
    menu.show(qsTr("%1 has no service").arg(name(sims, slot)), [
        {
            icon: icon,
            name: qsTr("Use %1").arg(name(sims, spare)),
            act: () => act(spare)
        }
    ]);
    return true;
}

// The other SIM than `slot`; the first when it is none.
function other(sims, slot) {
    const sim = sims.find(s => s.slot !== slot);
    return sim ? sim.slot : slot;
}

// The tabs that narrow a list to one SIM.
function filters(sims) {
    return [{
        id: "0",
        name: qsTr("All")
    }].concat(sims.map(s => ({
        id: String(s.slot),
        name: tag(sims, s.slot)
    })));
}
