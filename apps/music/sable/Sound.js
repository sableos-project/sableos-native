.pragma library

// The equalizer's bands and presets, in dB, as sabled's sound.rs has them.
const bands = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"];
const most = 12;
const presets = [
    { id: "flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0] },
    { id: "bass", gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0] },
    { id: "treble", gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6] },
    { id: "rock", gains: [4, 3, 2, 0, -1, -1, 1, 2, 3, 4] },
    { id: "jazz", gains: [3, 2, 1, 2, -1, -1, 0, 1, 2, 3] },
    { id: "classical", gains: [3, 2, 1, 0, 0, 0, -1, -1, 1, 2] },
    { id: "voice", gains: [-6, -4, -2, 1, 3, 4, 4, 2, 0, -2] },
    { id: "quiet", gains: [6, 4, 2, 0, -1, -1, 0, 2, 4, 5] }
];

function preset(id) {
    return presets.find(p => p.id === id) || null;
}

// The preset with these gains, or "" for the owner's own.
function named(gains) {
    const same = presets.find(p => p.gains.every((g, i) => Math.abs(g - gains[i]) < 0.05));
    return same ? same.id : "";
}

function set(gains, band, gain) {
    return gains.map((g, i) => i === band ? Math.max(-most, Math.min(most, Math.round(gain))) : g);
}

function told(gain) {
    return (gain > 0 ? "+" : "") + Math.round(gain);
}
