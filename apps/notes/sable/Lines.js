.pragma library

// A note's lines as they are typed and shown. A task is kept as "- [ ] milk"
// and shown with a box for the marks.

const EMPTY = "\u2610";
const TICKED = "\u2611";

function shown(text) {
    return text.split("\n").map(l => {
        const m = l.match(/^(\s*)[-*]?\s*\[([ xX])\] ?(.*)$/);
        return m ? m[1] + (m[2] === " " ? EMPTY : TICKED) + " " + m[3] : l;
    }).join("\n");
}

function stored(text) {
    return text.split("\n").map(l => l.replace(/^(\s*)([\u2610\u2611]) ?/, (all, space, box) => space + (box === EMPTY ? "- [ ] " : "- [x] "))).join("\n");
}

function lineAt(text, position) {
    const start = text.lastIndexOf("\n", position - 1) + 1;
    const end = text.indexOf("\n", position);
    return { start: start, text: text.slice(start, end < 0 ? text.length : end) };
}

// What a line starts with: { mark, length }, mark "task", "ticked", "bullet"
// or "".
function startOf(line) {
    const m = line.match(/^(\s*)([\u2610\u2611\u2022-]) /);
    if (!m)
        return { mark: "", indent: line.match(/^\s*/)[0], length: 0 };
    return { mark: m[2] === EMPTY ? "task" : m[2] === TICKED ? "ticked" : "bullet", indent: m[1], length: m[0].length };
}

// The boxes in the text: [{ at, ticked }].
function boxes(text) {
    const out = [];
    const finder = /^\s*[\u2610\u2611]/gm;
    for (let m = finder.exec(text); m; m = finder.exec(text))
        out.push({ at: m.index + m[0].length - 1, ticked: m[0].endsWith(TICKED) });
    return out;
}

// "3 of 8 left", and "" without tasks.
function left(content) {
    const all = boxes(shown(String(content || "")));
    return all.length === 0 ? "" : qsTr("Tasks, %1 of %2 left").arg(all.filter(b => !b.ticked).length).arg(all.length);
}

// The one line of a note's text under its title, without its marks.
function preview(text) {
    const lines = text.split("\n").filter(l => l.trim() !== "").slice(1);
    return lines.join(" ").replace(/[\u2610\u2611\u2022] /g, "").replace(/\s+/g, " ").trim();
}

function plainTitle(text) {
    return text.replace(/^\s*[\u2610\u2611\u2022] /, "").trim();
}
