.pragma library

// The signs printed on a BlackBerry keyboard's letters, for where only
// numbers make sense: no Alt then.
const signs = {
    "w": "1", "e": "2", "r": "3", "s": "4", "d": "5", "f": "6", "z": "7", "x": "8", "c": "9",
    "a": "*", "g": "/", "i": "-", "o": "+", "t": "(", "y": ")", "m": ".", "n": ",", "b": "!", "q": "#"
};

function sign(text) {
    return signs[String(text).toLowerCase()] || text;
}

function digit(text) {
    const s = sign(text);
    return /^[0-9]$/.test(s) ? s : "";
}
