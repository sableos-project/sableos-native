// The letters whose keys have 0 to 9 printed on them. A PIN is only digits, so
// they type their digit there without Alt. The device profile's (PIN_LETTERS),
// or a BlackBerry keyboard's (q25.xkb-symbols' Alt layer), whose 0 is no letter.
// Not a library: it reads the DeviceProfile of the page that imports it.
const letters = lettersOf(typeof DeviceProfile !== "undefined" && DeviceProfile ? DeviceProfile.pinLetters : "");

function lettersOf(profile) {
    return profile ? profile.split("") : ["", "W", "E", "R", "S", "D", "F", "Z", "X", "C"];
}

// The digit a key types in a PIN, or "".
function digit(key) {
    if (key >= 0x30 && key <= 0x39)
        return String.fromCharCode(key);
    const at = letters.indexOf(String.fromCharCode(key));
    return at >= 0 ? String(at) : "";
}

// The letter that types digit d, or "".
function letter(d) {
    return letters[Number(d)] || "";
}
