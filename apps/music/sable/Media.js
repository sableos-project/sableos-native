.pragma library

// What the Media app knows about its lists, apart from the QML that shows them.

const FM = "fm:";
// marathon-radiod names a recording "2026-12-23 15.52.08 FM 106.9 Classic.opus".
const RECORDING = /\/Recordings\/((\d{4})-(\d\d)-(\d\d) (\d\d)\.(\d\d)\.(\d\d) FM (\d+\.\d)(?: (.*))?\.opus)$/;

const LOWEST = 87500;
const HIGHEST = 108000;

function isFm(station) {
    return station !== null && station !== undefined && String(station.id).startsWith(FM);
}

function khz(station) {
    return isFm(station) ? Number(station.id.substring(FM.length)) : 0;
}

function mhz(khz) {
    return (khz / 1000).toFixed(1);
}

function clamp(khz) {
    return Math.max(LOWEST, Math.min(HIGHEST, Math.round(khz / 100) * 100));
}

function parse(json, fallback) {
    try {
        const v = JSON.parse(json);
        return v !== null && typeof v === "object" && Array.isArray(v) === Array.isArray(fallback) ? v : fallback;
    } catch (e) {
        return fallback;
    }
}

function recording(track) {
    let path = String(track.path);
    if (path.startsWith("file://"))
        path = path.substring(7);
    const m = RECORDING.exec(path);
    if (!m)
        return null;
    return {
        file: m[1],
        date: new Date(+m[2], +m[3] - 1, +m[4], +m[5], +m[6], +m[7]),
        mhz: m[8],
        station: m[9] || ""
    };
}

// The library's tracks as songs and FM recordings, the newest recording first.
function split(tracks) {
    const songs = [];
    const recordings = [];
    for (const t of tracks) {
        const r = recording(t);
        // Saved podcasts and audiobooks have pages of their own.
        if (/\/Music\/(Podcasts|Audiobooks)\//.test(t.path))
            continue;
        if (r)
            recordings.push({ track: t, info: r });
        else
            songs.push(t);
    }
    recordings.sort((a, b) => b.info.date - a.info.date);
    return { songs: songs, recordings: recordings };
}

function byFrequency(stations) {
    return stations.filter(isFm).sort((a, b) => khz(a) - khz(b));
}

// The station next to `from` kHz going up or down, wrapping round the band.
function neighbour(stations, from, up) {
    const list = byFrequency(stations);
    if (list.length === 0)
        return null;
    if (up)
        return list.find(s => khz(s) > from) || list[0];
    return list.filter(s => khz(s) < from).pop() || list[list.length - 1];
}

// Stations once each, in order.
function unique(stations) {
    const seen = {};
    return stations.filter(s => !seen[s.id] && (seen[s.id] = true));
}

function duration(seconds) {
    const s = Math.max(0, Math.floor(seconds) || 0);
    const pad = n => (n < 10 ? "0" : "") + n;
    const h = Math.floor(s / 3600);
    const m = Math.floor(s % 3600 / 60);
    return h > 0 ? h + ":" + pad(m) + ":" + pad(s % 60) : m + ":" + pad(s % 60);
}

// How much is left of an episode, or how long it is, in whole minutes.
function minutes(seconds) {
    return Math.max(1, Math.round(seconds / 60));
}

function joined(parts) {
    return parts.filter(p => p).join(" · ");
}

// A preset key: the digit a key press typed, 1 to 9, else 0.
function digit(event) {
    if (event.key >= 0x31 && event.key <= 0x39)
        return event.key - 0x30;
    return /^[1-9]$/.test(event.text) ? Number(event.text) : 0;
}

// The preset `khz` is on, or 0.
function presetOf(presets, khz) {
    for (let n = 1; n <= 9; ++n) {
        if (presets[n] === khz)
            return n;
    }
    return 0;
}

function withPreset(presets, n, khz) {
    const next = {};
    for (let i = 1; i <= 9; ++i) {
        if (i === n)
            next[i] = khz;
        else if (presets[i] && presets[i] !== khz)
            next[i] = presets[i];
    }
    return next;
}

function freePreset(presets) {
    for (let n = 1; n <= 9; ++n) {
        if (!presets[n])
            return n;
    }
    return 0;
}

// Audiobooks in `order`: "heard" has those begun first, the last heard at
// the top, then those not begun and the finished ones, each by title.
function shelf(books, order) {
    const text = (a, b) => a.name.localeCompare(b.name);
    const over = b => b.new === 0;
    const begun = b => !over(b) && b.part > 0;
    const last = (a, b) => (b.used || 0) - (a.used || 0) || text(a, b);
    switch (order) {
    case "begun":
        return books.filter(begun).sort(last);
    case "finished":
        return books.filter(over).sort(last);
    case "title":
        return books.slice().sort(text);
    case "author":
        // Those without one at the end.
        return books.slice().sort((a, b) => (a.author === "") - (b.author === "") || a.author.localeCompare(b.author) || text(a, b));
    }
    return books.filter(begun).sort(last).concat(books.filter(b => !begun(b) && !over(b)).sort(text), books.filter(over).sort(last));
}
