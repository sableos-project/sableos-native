.pragma library
.import "../SettingsLogic.js" as Logic

// How SableOS groups what Settings lists (Logic.sections), and the words and
// icons for it. What a new Marathon brings and is not named here goes to the
// end, under More, so that nothing is ever missing.
const groups = [
    { title: qsTr("Used most"), pages: ["wifi", "cellular", "bluetooth", "display", "backscreen", "sound", "battery"] },
    { title: qsTr("Phone"), pages: ["security", "notifications", "keyboard", "trackpad", "assistkey", "keys", "quicksettings", "ambience", "datetime", "storage", "nfc"] },
    { title: qsTr("Accounts and apps"), pages: ["accounts", "appmanager", "android", "store", "pilot", "appsort", "hiddenapps", "themedapps"] },
    { title: qsTr("System"), pages: ["about", "updates", "developer", "terminal", "erase"] }
];

// On the page Security and privacy, and found by search.
const inside = ["permissions", "adblock", "privacyswitch"];

const icons = {
    wifi: "wifi", cellular: "signal", bluetooth: "bluetooth", display: "sun", backscreen: "phone", sound: "speaker", battery: "battery",
    security: "shield", notifications: "bell", keyboard: "keyboard", trackpad: "gestures", assistkey: "keypad", keys: "keypad",
    quicksettings: "equalizer", ambience: "picture", datetime: "clock", storage: "storage", nfc: "tap",
    accounts: "inbox", appmanager: "apps", android: "android", store: "store", pilot: "assistant",
    appsort: "grid", hiddenapps: "hidden", themedapps: "palette", about: "info", updates: "refresh",
    developer: "bug", terminal: "terminal", erase: "delete", permissions: "access", adblock: "block",
    privacyswitch: "private"
};

const names = {
    security: qsTr("Security and privacy"),
    sound: qsTr("Sound and alerts"),
    ambience: qsTr("Wallpaper"),
    about: qsTr("About this phone"),
    adblock: qsTr("Ads and trackers"),
    permissions: qsTr("App access")
};

// Said where there is no state to show.
const about = {
    backscreen: qsTr("The time, notifications, calls and music"),
    security: qsTr("Lock, app access, Vault, Spaces"),
    notifications: qsTr("Which apps, and the lock screen"),
    keyboard: qsTr("Typing, shortcuts, keys"),
    quicksettings: qsTr("What the top menu shows"),
    accounts: qsTr("Contacts and calendars"),
    appmanager: qsTr("Access, notifications, removing"),
    store: qsTr("Sources and app updates"),
    about: qsTr("Name, model, version"),
    developer: qsTr("Remote connection, logs"),
    erase: qsTr("Everything, to start again"),
    terminal: qsTr("Opens the app"),
    permissions: qsTr("Camera, microphone, location and more")
};

// Everyday words for a thing, beside Marathon's own keywords.
const words = {
    display: "font letters bigger smaller zoom dark light",
    security: "privacy vault spaces private safe code",
    permissions: "spy tracking gps",
    cellular: "internet signal mobile phone number",
    battery: "charge power lasts",
    ambience: "picture background",
    erase: "reset factory"
};

function idOf(entry) {
    return entry.page || entry.app;
}

function name(entry) {
    return names[idOf(entry)] || entry.title;
}

// The groups with their entries, of the entries there are on this phone.
function grouped(entries) {
    const left = entries.filter(e => inside.indexOf(idOf(e)) < 0);
    const out = groups.map(g => ({
        title: g.title,
        entries: g.pages.map(id => left.find(e => idOf(e) === id)).filter(e => e)
    }));
    const placed = [].concat(...groups.map(g => g.pages));
    out.push({
        title: qsTr("More"),
        entries: left.filter(e => placed.indexOf(idOf(e)) < 0)
    });
    return out.filter(g => g.entries.length > 0);
}

// What Marathon has on another page.
const own = [
    { page: "backscreen", title: qsTr("Back screen"), keywords: "back rear second small screen display clock notifications music calls" }
];

function everything() {
    return own.concat(...Logic.sections.map(s => s.entries));
}

// Marathon's search, then what only the words above find.
function search(query) {
    const found = Logic.search(query);
    const wanted = Logic.words(query);
    if (wanted.length === 0)
        return [];
    const more = everything().filter(e => {
        const hay = Logic.words([name(e), words[idOf(e)] || "", e.keywords].join(" "));
        return !found.some(f => idOf(f) === idOf(e)) && wanted.every(w => hay.some(h => h.indexOf(w) === 0));
    });
    // What is called so comes before what only has to do with it.
    const called = e => {
        const names = Logic.words(name(e));
        return wanted.every(w => names.some(n => n.indexOf(w) === 0));
    };
    const all = found.concat(more);
    return all.filter(called).concat(all.filter(e => !called(e)));
}
