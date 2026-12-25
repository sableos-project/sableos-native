.pragma library

// How a page looks, and where a place in a book is.

const themes = {
    "night": {
        name: qsTr("Black"),
        paper: "#000000",
        ink: "#E6E6E6",
        soft: "#A6A6A6",
        line: "#262626"
    },
    "sepia": {
        name: qsTr("Sepia"),
        paper: "#F2E6CF",
        ink: "#33261A",
        soft: "#6B5A45",
        line: "#D6C6A8"
    },
    "day": {
        name: qsTr("White"),
        paper: "#FFFFFF",
        ink: "#111111",
        soft: "#5C5C5C",
        line: "#DDDDDD"
    }
};
const themeOrder = ["night", "sepia", "day"];
const sizes = [11, 13, 14.5, 16, 18, 20, 23, 26, 30, 36, 42];
const aligns = ["left", "justify", "book"];
// Before the owner's own: the phone's usual ones, and those that the image
// adds (sable/device/common/image/extras.txt and files/usr/share/fonts), where it
// has them. The last four are made to be easy to read.
const fonts = ["serif", "sans", "Merriweather", "EB Garamond", "Vollkorn", "Linux Libertine", "Liberation Serif", "Literata", "Lato", "Open Sans", "Andika", "Atkinson Hyperlegible", "Lexend", "OpenDyslexic"];
const fontNames = {
    "serif": qsTr("With serifs"),
    "sans": qsTr("Plain")
};
const plainFonts = ["sans", "Lato", "Open Sans", "Andika", "Atkinson Hyperlegible", "Lexend", "OpenDyslexic"];

function fontsOf(families) {
    return fonts.filter(f => f in fontNames || families.includes(f));
}
const alignNames = [qsTr("Left"), qsTr("Even edges"), qsTr("As the book")];
// What goes by steps: the least, the most, the step, and what it is at first.
const ranges = {
    "spacing": [0.8, 2, 0.05, 1.35],
    "letters": [-2, 5, 0.5, 0],
    "words": [-2, 4, 0.5, 0],
    "margin": [8, 96, 4, 20],
    "gap": [0, 40, 2, 12],
    "indent": [0, 4, 0.5, 0]
};

// The owner's choices out of what is kept, each one that can be.
function look(json) {
    let kept = {};
    try {
        kept = JSON.parse(json) || {};
    } catch (e) {}
    const one = (value, all, usual) => all.includes(value) ? value : usual;
    const chosen = {
        theme: one(kept.theme, themeOrder, "night"),
        // "serif", "sans", or the name of a font of the owner's.
        font: typeof kept.font === "string" && kept.font !== "" ? kept.font : "serif",
        size: one(kept.size, sizes, 18),
        align: one(kept.align, aligns, kept.justify === true ? "justify" : "left"),
        hyphens: kept.hyphens === true,
        own: kept.own !== false
    };
    for (const key in ranges) {
        const range = ranges[key];
        const value = kept[key];
        chosen[key] = typeof value === "number" && value >= range[0] && value <= range[1] ? value : range[3];
    }
    return chosen;
}

// A step on in a range, without what adding fractions leaves behind.
function along(key, value, by) {
    const range = ranges[key];
    return Math.round(Math.max(range[0], Math.min(range[1], value + by * range[2])) * 100) / 100;
}

function changed(look, key, value) {
    return JSON.stringify(Object.assign({}, look, {
        [key]: value
    }));
}

function step(all, value, by) {
    return all[Math.max(0, Math.min(all.length - 1, all.indexOf(value) + by))];
}

function after(all, value) {
    return all[(all.indexOf(value) + 1) % all.length];
}

// How far along the book is: the chapters before, and `within` this one.
function progress(sizes, chapter, within) {
    const all = sizes.reduce((sum, n) => sum + n, 0);
    if (!all)
        return 0;
    const before = sizes.slice(0, chapter).reduce((sum, n) => sum + n, 0);
    return Math.max(0, Math.min(1, (before + (sizes[chapter] || 0) * within) / all));
}

function percent(progress) {
    return Math.round(progress * 100) + "%";
}

// The entry of the contents a chapter is under: the last one before it.
function heading(contents, chapter) {
    let found = -1;
    contents.forEach((entry, i) => {
        if (entry.chapter <= chapter && (found < 0 || entry.chapter > contents[found].chapter))
            found = i;
    });
    return found;
}

const sorts = ["opened", "title", "author", "added", "progress"];
const sortNames = {
    "opened": qsTr("Last opened"),
    "title": qsTr("Title"),
    "author": qsTr("Author"),
    "added": qsTr("Newest first"),
    "progress": qsTr("How far read")
};

// Comics are listed by themselves.
function isComic(book) {
    return /\.(cbz|cbr)$/i.test(book.path || "");
}

// Books as the shelf has them. `view` is "reading", those begun and not
// finished, the last first; "all" books or "comics", in the order of `sort`;
// or "finished", of both. Words look through the comics from there, else
// through the books.
function shelf(books, view, words, sort) {
    const wanted = words.trim().toLowerCase().split(/\s+/).filter(w => w);
    const matches = b => wanted.every(w => (b.title + " " + b.author).toLowerCase().includes(w));
    const plain = b => b.title.replace(/^(the|a|an)\s+/i, "");
    const byTitle = (a, b) => plain(a).localeCompare(plain(b));
    // By the last of their names, as on a shelf.
    const last = b => (b.author || "").split(",")[0].trim().split(/\s+/).pop();
    const added = (a, b) => (b.added || 0) - (a.added || 0) || byTitle(a, b);
    const orders = {
        // Those never opened after the others, the newest first.
        "opened": (a, b) => (b.opened || 0) - (a.opened || 0) || added(a, b),
        "title": byTitle,
        // Without an author last, wherever the language would put an empty name.
        "author": (a, b) => !last(a) - !last(b) || last(a).localeCompare(last(b)) || byTitle(a, b),
        "added": added,
        "progress": (a, b) => b.progress - a.progress || byTitle(a, b)
    };
    if (wanted.length > 0 && view !== "comics")
        view = "all";
    const shown = b => view === "finished" ? finished(b) : isComic(b) === (view === "comics") && (view !== "reading" || b.opened > 0 && !finished(b));
    return books.filter(b => matches(b) && shown(b)).sort(view === "reading" ? orders.opened : orders[sort] || orders.opened);
}

function finished(book) {
    return book.progress >= 0.995;
}

function begun(book) {
    if (book.fault)
        return qsTr("Cannot be opened");
    if (!book.opened)
        return "";
    return finished(book) ? qsTr("Read") : percent(book.progress);
}

// Words that hold no markup, to be shown among some that do.
function plain(text) {
    return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// And the words of a block, without its markup, letter for letter as they
// are shown but for the soft hyphens.
function bare(text) {
    return text.replace(/\u00AD/g, "").replace(/<br>/g, "\n").replace(/<[^>]*>/g, "").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
}

// What parts words, in the scripts of India too.
const BETWEEN = /[\s\d.,;:!?"()\[\]{}<>\/\\|*&%$#@+=^_~`\u00A0-\u00BF\u0964-\u0970\u09E6-\u09EF\u0AE6-\u0AEF\u0A66-\u0A6F\u0BE6-\u0BEF\u0C66-\u0C6F\u0CE6-\u0CEF\u0D66-\u0D6F\u0B66-\u0B6F\u2002-\u200A\u2010-\u2018\u201A-\u2027\u2030-\u205E\u2122]+/;

// Before or after a word, and not of it.
const EDGE = /[\s.,;:!?"'()\[\]\u00AB\u00BB\u0964\u0965\u2010-\u201F\u2026-]/;
const DIGIT = /[\d\u0966-\u096F\u09E6-\u09EF\u0A66-\u0A6F\u0AE6-\u0AEF\u0B66-\u0B6F\u0BE6-\u0BEF\u0C66-\u0C6F\u0CE6-\u0CEF\u0D66-\u0D6F]/;

// Whether there is a word or a number in it.
function says(text) {
    return DIGIT.test(text) || text.split(BETWEEN).some(w => w !== "");
}

// The words in `blocks` one may want to look up: once each, the longest,
// which are the rarest, first.
function wordsOf(blocks) {
    const seen = {};
    const words = [];
    for (const block of blocks) {
        for (const word of bare(block.text || "").split(BETWEEN)) {
            const bare = word.replace(/^['\u2019-]+|['\u2019-]+$/g, "");
            const key = bare.toLowerCase();
            if (bare.length > 3 && !Object.prototype.hasOwnProperty.call(seen, key)) {
                seen[key] = true;
                words.push(bare);
            }
        }
    }
    return words.map((word, i) => ({
                word: word,
                at: i
            })).sort((a, b) => b.word.length - a.word.length || a.at - b.at).map(w => w.word);
}

// The kinds of highlight, as Vaachak has them.
const kinds = [
    {
        id: "general",
        name: qsTr("General"),
        color: "#F5C518"
    },
    {
        id: "research",
        name: qsTr("Research"),
        color: "#2E9BD6"
    },
    {
        id: "quotes",
        name: qsTr("Quotes"),
        color: "#22C322"
    },
    {
        id: "characters",
        name: qsTr("Characters"),
        color: "#B56BE0"
    },
    {
        id: "recap",
        name: qsTr("Recap"),
        color: "#FF8A3D"
    }
];

function kindOf(id) {
    return kinds.find(k => k.id === id) || kinds[0];
}

// What of block `n`, `long` letters, lies between `range`'s ends, or null.
function within(range, n, long) {
    if (!range || n < range.block || n > range.to_block)
        return null;
    const from = n === range.block ? range.from : 0;
    const to = n === range.to_block ? range.to : long;
    return to > from ? [from, to] : null;
}

// The words between them.
function textOf(range, blocks) {
    const parts = [];
    for (let n = range.block; n <= range.to_block; n++) {
        const text = bare((blocks[n] || {}).text || "");
        const part = within(range, n, text.length);
        if (part)
            parts.push(text.slice(part[0], part[1]));
    }
    return parts.join("\n");
}

// `html`, a block's text, with `spans` ([{ from, to, style }]) laid over its
// letters. The last of two over one letter counts.
function painted(html, spans) {
    if (spans.length === 0)
        return html;
    const on = at => {
        for (let i = spans.length - 1; i >= 0; i--)
            if (at >= spans[i].from && at < spans[i].to)
                return spans[i].style;
        return "";
    };
    let out = "";
    let style = "";
    let at = 0;
    const turn = to => {
        if (to === style)
            return;
        out += (style ? "</span>" : "") + (to ? "<span style=\"" + to + "\">" : "");
        style = to;
    };
    const parts = html.match(/<[^>]*>|&[a-z]+;|[^<&]+|[<&]/g) || [];
    for (const part of parts) {
        if (part[0] === "<" && part.length > 1) {
            // Tags do not cross.
            turn("");
            out += part;
            if (part === "<br>")
                at++;
        } else if (part[0] === "&") {
            turn(on(at++));
            out += part;
        } else {
            for (const c of part) {
                if (c !== "\u00AD") {
                    turn(on(at));
                    at += c.length;
                }
                out += c;
            }
        }
    }
    turn("");
    return out;
}

// What Qt takes as rich text for a block, set as `look` and the book say.
// `u` is a design unit in pixels.
function html(block, look, family, spans, u) {
    const text = block.kind === "text" || block.kind === undefined;
    const own = look.own === true;
    const title = block.kind === "title" || block.kind === "heading";
    let align = own ? block.align || "" : "";
    // What stands in the middle or at the right does so for a reason.
    if (align !== "center" && align !== "right")
        align = title || block.kind === "code" || look.align === undefined ? "left" : look.align === "book" ? align || "left" : look.align;
    const size = (look.size || 18) * u;
    const indent = !text || align === "center" || align === "right" ? 0 : own && look.indent === 0 && block.indent !== undefined ? block.indent : look.indent || 0;
    const style = ["margin:0", "white-space:pre-wrap", "line-height:" + Math.round((title ? 1.15 : look.spacing || 1.35) * 100) + "%", "text-indent:" + Math.round(indent * size) + "px", "font-family:" + family, "text-align:" + align];
    const linked = painted(block.text || "", spans).replace(/<a href=/g, "<a style=\"color:#2E9BD6;text-decoration:none\" href=");
    return "<p style=\"" + style.join(";") + "\">" + linked + "</p>";
}

// The names of a font and of those that have the letters it lacks, by the
// scripts in `text`.
const scripts = [[/[\u0900-\u097F]/, "Devanagari"], [/[\u0980-\u09FF]/, "Bengali"], [/[\u0A00-\u0A7F]/, "Gurmukhi"], [/[\u0A80-\u0AFF]/, "Gujarati"], [/[\u0B00-\u0B7F]/, "Oriya"], [/[\u0B80-\u0BFF]/, "Tamil"], [/[\u0C00-\u0C7F]/, "Telugu"], [/[\u0C80-\u0CFF]/, "Kannada"], [/[\u0D00-\u0D7F]/, "Malayalam"]];

function family(font, sans, text) {
    const style = sans ? "Noto Sans " : "Noto Serif ";
    const names = [font].concat(scripts.filter(s => s[0].test(text)).map(s => style + s[1]));
    if (/[\u0600-\u06FF]/.test(text))
        names.push("Noto Nastaliq Urdu");
    return names.map(n => "'" + n.replace(/['"\\;]/g, "") + "'").join(",");
}

// The links in a block: [{ to, text }].
function links(block) {
    const found = [];
    (block.text || "").replace(/<a href="([^"]*)">(.*?)<\/a>/g, (all, to, text) => {
        found.push({
            to: to,
            text: bare(text)
        });
        return all;
    });
    return found;
}

// Where a link leads: { web }, or { chapter, id, note }, a note to be shown
// where one is.
function leads(link) {
    if (/^https?:/.test(link.to))
        return {
            web: link.to
        };
    const parts = /^(note:)?book:(\d+):(.*)$/.exec(link.to);
    if (!parts)
        return null;
    const id = decodeURIComponent(parts[3]);
    return {
        chapter: Number(parts[2]),
        id: id,
        note: id !== "" && (!!parts[1] || /^[\s\[(]*([\d\u0966-\u096F]{1,4}|[*\u2020\u2021\u00A7]+|[a-z])[\s\])]*$/i.test(link.text))
    };
}

// The chapter that is `progress` along the book, and how far into it.
function locate(sizes, progress) {
    const all = sizes.reduce((sum, n) => sum + n, 0);
    let left = Math.max(0, Math.min(1, progress)) * all;
    for (let i = 0; i < sizes.length; i++) {
        if (left < sizes[i] || i === sizes.length - 1)
            return {
                chapter: i,
                within: sizes[i] > 0 ? Math.min(1, left / sizes[i]) : 0
            };
        left -= sizes[i];
    }
    return {
        chapter: 0,
        within: 0
    };
}

// Comics and PDFs are pages, not words.
function isPages(path) {
    return /\.(cbz|cbr|pdf)$/i.test(path);
}

function bytes(n) {
    return n >= 1e6 ? qsTr("%1 MB").arg((n / 1e6).toFixed(1)) : qsTr("%1 kB").arg(Math.max(1, Math.round(n / 1e3)));
}

const GUTENBERG = {
    title: qsTr("Project Gutenberg"),
    url: "https://www.gutenberg.org/ebooks.opds/",
    // The description of its search that its pages point to is not there.
    search: "https://www.gutenberg.org/ebooks/search.opds/?query={searchTerms}"
};

const STANDARD = {
    title: qsTr("Standard Ebooks"),
    about: qsTr("Classics, carefully set"),
    url: "https://standardebooks.org/ebooks",
    search: "https://standardebooks.org/ebooks?query={searchTerms}"
};
const MANYBOOKS = {
    title: qsTr("ManyBooks"),
    about: qsTr("Free books of all kinds"),
    url: "https://manybooks.net/opds",
    search: "https://manybooks.net/opds/search?q={searchTerms}"
};

// Wikisource, in the languages of India.
function wikisources() {
    const all = [["hi", "हिन्दी", qsTr("Hindi")], ["mr", "मराठी", qsTr("Marathi")], ["sa", "संस्कृतम्", qsTr("Sanskrit")], ["gu", "ગુજરાતી", qsTr("Gujarati")], ["bn", "বাংলা", qsTr("Bengali")], ["ta", "தமிழ்", qsTr("Tamil")], ["te", "తెలుగు", qsTr("Telugu")], ["kn", "ಕನ್ನಡ", qsTr("Kannada")], ["ml", "മലയാളം", qsTr("Malayalam")], ["pa", "ਪੰਜਾਬੀ", qsTr("Punjabi")], ["or", "ଓଡ଼ିଆ", qsTr("Odia")], ["as", "অসমীয়া", qsTr("Assamese")]];
    return all.map(l => {
        const api = "https://" + l[0] + ".wikisource.org/w/api.php?action=query&format=json&formatversion=2";
        return {
            title: l[1],
            about: l[2],
            url: api + "&list=mostviewed&pvimlimit=100&meta=siteinfo&siprop=general",
            search: api + "&list=search&srnamespace=0&srprop=&srlimit=20&srsearch={searchTerms}"
        };
    });
}

// The catalogs the owner added: [{ title, url }].
function catalogs(json) {
    try {
        const kept = JSON.parse(json);
        return Array.isArray(kept) ? kept.filter(c => c && c.url) : [];
    } catch (e) {
        return [];
    }
}

// The shelf's book that a catalog's is: of its title, and by the same person
// however the name is written ("Melville, Herman, 1819-1891").
// Else the file that taking it made, which is named after it.
function owned(books, offer) {
    const words = name => (name || "").toLowerCase().split(/[\s\d.,;:'"!?()\-\u2010-\u2019\u201C\u201D]+/).filter(w => w !== "");
    const plain = title => words(title).join("");
    const person = words(offer.author);
    const file = b => plain((b.path || "").split("/").pop().replace(/\.[^.]*$/, ""));
    const taken = b => !b.fault && plain(offer.title) !== "" && file(b) === plain(offer.title) && /\/Books\/[^\/]*$/.test(b.path);
    return books.find(b => {
        const mine = words(b.author);
        const same = person.length <= mine.length ? person.every(w => mine.includes(w)) : mine.every(w => person.includes(w));
        return !b.fault && mine.length > 0 && person.length > 0 && same && plain(b.title) !== "" && plain(b.title) === plain(offer.title);
    }) || books.find(taken) || null;
}
