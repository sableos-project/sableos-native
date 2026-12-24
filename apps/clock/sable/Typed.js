.pragma library

// Times typed as digits.

// "645", "0645" -> { hour, minute }, null for no such time.
function time(digits) {
    const hour = Number(digits.slice(0, -2)), minute = Number(digits.slice(-2));
    return digits.length >= 3 && hour < 24 && minute < 60 ? { hour: hour, minute: minute } : null;
}

// As on a microwave: "530" is 5 min 30 s and "90" is 90 s.
function seconds(digits) {
    const d = digits.padStart(6, "0");
    return Number(d.slice(0, 2)) * 3600 + Number(d.slice(2, 4)) * 60 + Number(d.slice(4));
}

// "00:05:30" from what is typed so far.
function shown(digits) {
    const d = digits.padStart(6, "0");
    return d.slice(0, 2) + ":" + d.slice(2, 4) + ":" + d.slice(4);
}

// How long, in words: "5 min", "1 h 30 min".
function lengthText(seconds) {
    const h = Math.floor(seconds / 3600), m = Math.floor(seconds % 3600 / 60), s = seconds % 60;
    return [h ? qsTr("%1 h").arg(h) : "", m ? qsTr("%1 min").arg(m) : "", s ? qsTr("%1 s").arg(s) : ""].filter(t => t !== "").join(" ");
}
