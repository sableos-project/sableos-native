// The signs printed on the keyboard's letters, for where only numbers make
// sense: no Alt then. From A to Z, they are the device profile's (key_signs in
// devices/<vendor>/<phone>/device.toml), or a BlackBerry keyboard's.
// Not a library: it reads what marathon-app-runner tells the page.
const signs = signsOf(typeof MARATHON_KEY_SIGNS !== "undefined" ? MARATHON_KEY_SIGNS : "");

function signsOf(printed) {
    const all = printed.length === 26 ? printed : "*!9526/:-;'\".,+@#34(_?18)7";
    const out = {};
    for (let i = 0; i < 26; i++)
        out[String.fromCharCode(97 + i)] = all[i];
    return out;
}

function sign(text) {
    return signs[String(text).toLowerCase()] || text;
}

function digit(text) {
    const s = sign(text);
    return /^[0-9]$/.test(s) ? s : "";
}

// What a key types while dialling: itself, or the sign printed on it.
function dialKey(text) {
    const s = sign(text);
    return /^[0-9*#+]$/.test(s) ? s : "";
}
