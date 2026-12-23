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
const fonts = ["serif", "sans"];
const sizes = [13, 14.5, 16, 18, 20, 23, 26, 30, 36];
const spacings = [1.15, 1.35, 1.6];
const spacingNames = [qsTr("Close"), qsTr("Normal"), qsTr("Wide")];

// The owner's choices out of what is kept, each one that can be.
function look(json) {
    let kept = {};
    try {
        kept = JSON.parse(json) || {};
    } catch (e) {}
    const one = (value, all, usual) => all.includes(value) ? value : usual;
    return {
        theme: one(kept.theme, themeOrder, "night"),
        font: one(kept.font, fonts, "serif"),
        size: one(kept.size, sizes, 18),
        spacing: one(kept.spacing, spacings, 1.35),
        justify: kept.justify === true
    };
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

// Books as the shelf has them. `view` is "reading", those begun and not
// finished, the last first, or "all", by title.
function shelf(books, view, words) {
    const wanted = words.trim().toLowerCase().split(/\s+/).filter(w => w);
    const matches = b => wanted.every(w => (b.title + " " + b.author).toLowerCase().includes(w));
    const plain = b => b.title.replace(/^(the|a|an)\s+/i, "");
    if (wanted.length > 0)
        view = "all";
    return books.filter(b => matches(b) && (view === "all" || (b.opened > 0 && b.progress < 0.995))).sort((a, b) => view === "all" ? plain(a).localeCompare(plain(b)) : b.opened - a.opened);
}

function begun(book) {
    if (book.fault)
        return qsTr("Cannot be opened");
    if (!book.opened)
        return "";
    return book.progress >= 0.995 ? qsTr("Read") : percent(book.progress);
}
