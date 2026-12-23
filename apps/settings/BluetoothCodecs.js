.pragma library

// What each codec is worth, best first: its order in the list, and a line
// about it. Bit rates are what the codec sends at its best here.
const KNOWN = [
    ["LDAC", qsTr("Best quality, up to 990 kbit/s at 96 kHz")],
    ["aptX HD", qsTr("High quality, 576 kbit/s at 24 bits")],
    ["LC3", qsTr("LE Audio, good quality at a low bit rate")],
    ["aptX", qsTr("Good quality, 352 kbit/s")],
    ["SBC-XQ", qsTr("Good quality, up to 552 kbit/s")],
    ["AAC", qsTr("Made for Apple headphones, up to 320 kbit/s")],
    ["Opus", qsTr("Good quality, few headphones have it")],
    ["aptX-LL", qsTr("Short delay, for video and games")],
    ["SBC", qsTr("Every headphone has it, up to 328 kbit/s")]
];

function _key(label) {
    return String(label).toLowerCase().replace(/[^a-z0-9]/g, "");
}

function _rank(label) {
    const i = KNOWN.findIndex(k => _key(k[0]) === _key(label));
    return i < 0 ? KNOWN.length : i;
}

function describe(label) {
    const i = _rank(label);
    return i < KNOWN.length ? KNOWN[i][1] : "";
}

function sorted(codecs) {
    return codecs.slice().sort((a, b) => _rank(a.label) - _rank(b.label));
}

// A device that says what it is called. BlueZ calls the others by their
// address with dashes.
function isNamed(device) {
    const name = String(device.alias || device.name || "").trim();
    return name !== "" && !/^([0-9A-F]{2}[-:]){5}[0-9A-F]{2}$/i.test(name);
}

// The named devices, the strongest signal first. A device BlueZ has no
// signal for, 0, goes last.
function named(devices) {
    const signal = d => d.rssi || -999;
    return devices.filter(isNamed).sort((a, b) => signal(b) - signal(a));
}
