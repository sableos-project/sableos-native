.pragma library
.import "ui/Look.js" as Shared

// The palette every app has.
const black = Shared.black;
const raised = Shared.raised;
const line = Shared.line;
const muted = Shared.muted;
const ink = Shared.ink;
const accent = Shared.accent;
const alert = Shared.alert;

// Phosphor's glyphs, in fonts/MediaIcons.ttf.
const glyphs = {
    "dial": "\uE77E",
    "favourite": "\uE46A",
    "headphones": "\uE2A6",
    "new": "\uE3D4",
    "next": "\uE5A6",
    "pause": "\uE39E",
    "play": "\uE3D0",
    "playlist": "\uE6AA",
    "previous": "\uE5A4",
    "record": "\uE3EE",
    "scan": "\uEBB6",
    "search": "\uE30C",
    "shuffle": "\uE422",
    "song": "\uE340",
    "stations": "\uE2F0",
    "stop": "\uE46C",
    "online": "\uE288",
    "delete": "\uE4A6"
};
// Of them, those the filled font has too.
const filled = ["favourite", "record", "stop"];
