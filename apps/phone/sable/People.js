.pragma library
.import "../Phone.js" as Phone

// Contacts and calls as Sable's Phone and Contacts list and search them.

// What two spellings of one number share, as Phone.sameNumber compares them.
function numberKey(number) {
    const d = Phone.digits(number);
    return d.length < 9 ? d : d.slice(-9);
}

function numbers(contact) {
    return Phone.contactEntries(contact, "phones", "phone", "mobile").filter(e => e.value.trim() !== "");
}

function emails(contact) {
    return Phone.contactEntries(contact, "emails", "email", "home").filter(e => e.value.trim() !== "");
}

// Every number's contact, to name a long call log without searching it over
// and over.
function index(contacts) {
    const out = {};
    for (const c of contacts || []) {
        for (const e of numbers(c)) {
            const key = numberKey(e.value);
            if (key !== "" && !out[key])
                out[key] = c;
        }
    }
    return out;
}

// Each word typed starts a word of the name, the letters are the name's
// initials, or the digits are in a number.
function matchesName(name, query) {
    const typed = String(query).trim().toLowerCase().split(/\s+/);
    const words = String(name || "").toLowerCase().split(/[\s.,'()-]+/).filter(w => w !== "");
    if (typed.every(t => words.some(w => w.startsWith(t))))
        return true;
    return typed.length === 1 && typed[0].length > 1 && words.map(w => w[0]).join("").startsWith(typed[0]);
}

function matchesNumber(number, query) {
    const q = Phone.digits(query);
    return q !== "" && !/[a-z]/i.test(query) && Phone.digits(number).indexOf(q) >= 0;
}

function matches(contact, query) {
    return matchesName(contact.name, query) || numbers(contact).some(e => matchesNumber(e.value, query));
}

// A name's first and last part. One that is no person's, as far as can be
// told, stays whole: "Book club", "3 Guys Pizza", "Acme, Inc.".
const suffix = /^(jr|sr|ii|iii|iv|md|phd|esq)\.?$/i;
const company = /^(inc|llc|ltd|co|corp|gmbh|plc)\.?$/i;
const particles = ["van", "von", "de", "der", "den", "del", "della", "di", "da", "dos", "das", "du", "la", "le", "bin", "al", "ter", "ten"];
function nameParts(name) {
    const text = String(name || "").trim();
    const whole = {
        first: text,
        last: ""
    };
    if (/[\d&@]/.test(text))
        return whole;
    const comma = /^([^,]+),\s*([^,]+)$/.exec(text);
    if (comma && company.test(comma[2]))
        return whole;
    if (comma && !suffix.test(comma[2]))
        return {
            first: comma[2].trim(),
            last: comma[1].trim()
        };
    const words = text.split(/\s+/).map(w => w.replace(/,$/, ""));
    let end = words.length;
    while (end > 2 && suffix.test(words[end - 1]))
        end--;
    let start = end - 1;
    const lower = w => w.charAt(0) !== w.charAt(0).toUpperCase();
    if (start < 1 || company.test(words[start]) || (lower(words[start]) && !lower(words[0])))
        return whole;
    while (start > 1 && particles.includes(words[start - 1].toLowerCase()))
        start--;
    return {
        first: words.slice(0, start).concat(words.slice(end)).join(" "),
        last: words.slice(start, end).join(" ")
    };
}

// A name as listed: "Maya Chen", or "Chen, Maya" by last name.
function orderedName(name, byLast) {
    const parts = nameParts(name);
    if (parts.last === "")
        return parts.first;
    return byLast ? parts.last + ", " + parts.first : parts.first + " " + parts.last;
}

function letterOf(name) {
    // An accented initial goes with its plain letter.
    const c = String(name || "").trim().charAt(0).normalize("NFD").charAt(0).toUpperCase();
    return /^[A-Z]$/.test(c) ? c : "#";
}

function byName(contacts) {
    return contacts.slice().sort((a, b) => String(a.name || "").localeCompare(String(b.name || "")));
}

// [{ section, name, contact }], A to Z and "#" for the rest at the end.
function bookRows(contacts, query, onlyFavourites, byLast) {
    const q = String(query || "").trim();
    const rows = (contacts || []).filter(c => c && (!onlyFavourites || c.favorite) && (q === "" || matches(c, q))).map(c => {
        const name = orderedName(c.name, byLast);
        return {
            section: letterOf(name),
            name: name,
            contact: c
        };
    }).sort((a, b) => a.name.localeCompare(b.name));
    return rows.filter(r => r.section !== "#").concat(rows.filter(r => r.section === "#"));
}

// The first row of each letter.
function letters(rows) {
    const out = {};
    rows.forEach((r, i) => {
        if (out[r.section] === undefined)
            out[r.section] = i;
    });
    return out;
}

// The row for a letter of the strip: its first, or else the next letter's.
function rowFor(starts, strip, letter) {
    for (let i = strip.indexOf(letter); i >= 0 && i < strip.length; ++i) {
        if (starts[strip[i]] !== undefined)
            return starts[strip[i]];
    }
    return -1;
}

// A day as a number that sorts and compares: 20261223.
function day(date) {
    return date.getFullYear() * 10000 + (date.getMonth() + 1) * 100 + date.getDate();
}

// The call log, newest first: calls one after another with the same number,
// on the same day and of the same kind are one row.
function callRows(history, names, query) {
    const q = String(query || "").trim();
    const out = [];
    for (const c of history || []) {
        const number = String(c.number || "");
        const contact = number === "" ? null : names[numberKey(number)] || null;
        const name = contact ? contact.name : c.contactName && c.contactName !== "Unknown" ? c.contactName : "";
        if (q !== "" && !matchesName(name, q) && !matchesNumber(number, q))
            continue;
        const at = Phone.timestampMs(c.timestamp);
        const on = String(day(new Date(at)));
        const last = out[out.length - 1];
        if (last && last.type === c.type && last.section === on && numberKey(last.number) === numberKey(number))
            last.ids.push(c.id);
        else
            out.push({
                section: on,
                ids: [c.id],
                number: number,
                name: name,
                contact: contact,
                type: c.type,
                at: at,
                duration: Number(c.duration) || 0
            });
    }
    return out;
}

// The Phone page's rows while searching: people first, then calls with
// numbers nobody has.
function searchRows(contacts, history, names, query, byLast) {
    const people = bookRows(contacts, query, false, byLast).map(r => ({
                section: "people",
                name: r.name,
                contact: r.contact
            }));
    return people.concat(callRows(history, names, query).filter(r => !r.contact));
}

// Contacts for a number being dialled: digits anywhere in a number, or on
// the keypad the letters of a name.
const keypad = {
    "2": "abc",
    "3": "def",
    "4": "ghi",
    "5": "jkl",
    "6": "mno",
    "7": "pqrs",
    "8": "tuv",
    "9": "wxyz"
};
function dialMatches(contacts, dialled, count) {
    const d = Phone.digits(dialled);
    if (d.length < 2 || /[*#]/.test(dialled))
        return [];
    const spelled = word => d.length <= word.length && d.split("").every((n, i) => (keypad[n] || "").indexOf(word[i]) >= 0);
    const out = [];
    for (const c of byName((contacts || []).filter(c => c))) {
        const named = String(c.name || "").toLowerCase().split(/\s+/).some(spelled);
        const entry = numbers(c).find(e => Phone.digits(e.value).indexOf(d) >= 0) || (named ? numbers(c)[0] : null);
        if (entry)
            out.push({
                contact: c,
                number: entry.value
            });
        if (out.length === count)
            break;
    }
    return out;
}

// What a key types while dialling: itself, or on a BlackBerry keyboard the
// sign printed on a letter's key, without Alt.
const printed = {
    "w": "1",
    "e": "2",
    "r": "3",
    "s": "4",
    "d": "5",
    "f": "6",
    "z": "7",
    "x": "8",
    "c": "9",
    "a": "*",
    "q": "#",
    "o": "+"
};
function dialKey(text) {
    return /^[0-9*#+]$/.test(text) ? text : printed[String(text).toLowerCase()] || "";
}
