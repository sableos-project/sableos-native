.pragma library

// The phone's SIMs as Phone and Messages name and offer them. `sims` is
// Telephony.sims; slot 0 stands for "ask every time".

// "SIM 2 · T-Mobile"; the operator is left out while only its number is known.
function name(sims, slot) {
    const sim = sims.find(s => s.slot === slot);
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

// The other SIM than `slot`; the first when it is none.
function other(sims, slot) {
    const sim = sims.find(s => s.slot !== slot);
    return sim ? sim.slot : slot;
}
