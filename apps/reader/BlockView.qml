import QtQuick
import Sailfish.Silica 1.0
import "Reading.js" as Reading

// One block of a chapter: words, a picture or a rule. Places in its words are
// counted in letters, without the soft hyphens that only some lines show.
Item {
    id: view

    property real u: 1
    property var block: ({})
    property var look: ({})
    property var colors: ({})
    property string ownFont // the family of the owner's font, once it is loaded
    property bool found: false // where a search or the contents led
    property real tall: Infinity // a picture is never higher
    property var marks: [] // what is highlighted here: [{ from, to, kind, note }]
    property var chosen: null // what is being selected here: [from, to]
    readonly property bool title: block.kind === "title" || block.kind === "heading"
    readonly property bool picture: block.kind === "image"
    readonly property bool hasWords: !picture && block.kind !== "rule"
    readonly property string plain: hasWords ? Reading.bare(block.text || "") : ""
    readonly property real side: ((look.margin || 20) + (block.kind === "quote" ? 20 : 0)) * u
    readonly property real size: (look.size || 18) * (block.kind === "title" ? 1.45 : block.kind === "heading" ? 1.2 : block.kind === "code" ? 0.85 : 1) * u
    readonly property bool soft: (block.text || "").includes("\u00AD")

    height: picture ? image.height + (image.height > 0 ? 24 * u : 0) : block.kind === "rule" ? 36 * u : words.height + (title ? 26 : look.gap === undefined ? 12 : look.gap) * u
    onChosenChanged: mark()

    function mark() {
        if (chosen)
            words.select(place(chosen[0]), place(chosen[1]));
        else
            words.deselect();
    }

    // The letter at a place in the text as it is set, and back.
    function letter(place) {
        return soft ? words.getText(0, place).replace(/\u00AD/g, "").length : place;
    }
    function place(letter) {
        if (!soft)
            return Math.min(letter, words.length);
        const text = words.getText(0, words.length);
        let at = 0;
        for (let n = 0; at < text.length; at++)
            if (text[at] !== "\u00AD" && n++ === letter)
                break;
        return at;
    }

    // The top of the line that lies across `y`, or `y` where none does; and
    // of the line after it.
    function lineTop(y) {
        const line = lineAt(y);
        return line && y < words.y + line.y + line.height ? words.y + line.y : y;
    }
    function lineAfter(y) {
        const line = lineAt(y);
        return line ? words.y + line.y + words.height / Math.max(1, words.lineCount) : y;
    }
    function lineAt(y) {
        const inner = y - words.y;
        if (!hasWords || inner < 0 || inner >= words.height)
            return null;
        return words.positionToRectangle(words.positionAt(0, inner));
    }

    // The word at a point, or nearest to a letter on one side: { from, to }.
    function wordAt(x, y) {
        const inner = y - words.y;
        if (!hasWords || inner < 0 || inner >= words.height)
            return null;
        return wordHere(words.positionAt(x - words.x, inner));
    }
    function wordHere(place) {
        words.cursorPosition = Math.max(0, Math.min(words.length, place));
        words.selectWord();
        let from = letter(words.selectionStart);
        let to = letter(words.selectionEnd);
        mark();
        // Without the dash or quote that a word is taken with.
        while (from < to && Reading.EDGE.test(plain[from]))
            from++;
        while (to > from && Reading.EDGE.test(plain[to - 1]))
            to--;
        const text = plain.slice(from, to);
        return Reading.says(text) ? {
            from: from,
            to: to
        } : null;
    }
    function wordBy(from, by) {
        for (let at = from; at >= 0 && at < plain.length; at += by) {
            if (!Reading.says(plain[at]))
                continue;
            const word = wordHere(place(at));
            if (word && (by > 0 ? word.to > from : word.from <= from))
                return word;
        }
        return null;
    }
    function rectangle(letter) {
        const at = words.positionToRectangle(place(letter));
        return Qt.rect(words.x + at.x, words.y + at.y, at.width, at.height);
    }
    function linkAt(x, y) {
        return hasWords ? words.linkAt(x - words.x, y - words.y) : "";
    }

    Rectangle {
        x: view.side - 14 * view.u
        width: 3 * view.u
        height: words.height
        y: words.y
        color: "#2E9BD6"
        visible: view.found && !view.picture
    }
    TextEdit {
        id: words

        objectName: "words"
        x: view.side
        y: (view.title ? 14 : 0) * view.u
        width: view.width - 2 * x
        visible: view.hasWords
        // The page takes the touches and the keys.
        enabled: false
        readOnly: true
        persistentSelection: true
        cursorVisible: false
        selectionColor: "#2E9BD6"
        selectedTextColor: "#000000"
        text: view.hasWords ? Reading.html(view.block, view.look, Reading.family(font.family, Reading.plainFonts.includes(view.look.font), view.plain), view.marks.map(m => {
            const color = Reading.kindOf(m.kind).color;
            const part = at => parseInt(color.slice(at, at + 2), 16);
            return {
                from: m.from,
                to: m.to,
                style: "background-color:rgba(" + [part(1), part(3), part(5), 0.38].join(",") + ")" + (m.note ? ";text-decoration:underline" : "")
            };
        }), view.u) : ""
        textFormat: TextEdit.RichText
        wrapMode: TextEdit.Wrap
        textMargin: 0
        color: (view.block.kind === "quote" ? view.colors.soft : view.colors.ink) || "gray"
        font.family: view.block.kind === "code" ? "JetBrains Mono" : view.ownFont !== "" ? view.ownFont : view.look.font === "sans" ? Theme.fontFamily : Reading.fonts.indexOf(view.look.font) > 1 ? view.look.font : "Noto Serif"
        font.pixelSize: view.size
        font.weight: view.title ? Font.DemiBold : Font.Normal
        font.letterSpacing: (view.look.letters || 0) * view.u
        font.wordSpacing: (view.look.words || 0) * view.u
        onTextChanged: if (view.chosen)
            view.mark()
    }
    Image {
        id: image

        readonly property real ratio: view.block.width > 0 ? view.block.height / view.block.width : implicitWidth > 0 ? implicitHeight / implicitWidth : 0
        // As large as it is in the book, never larger than the page.
        readonly property real natural: view.block.width > 0 ? view.block.width * view.u * 0.75 : implicitWidth

        anchors.horizontalCenter: parent.horizontalCenter
        y: 12 * view.u
        visible: view.picture
        width: view.picture ? Math.min(view.width - 2 * view.side, Math.max(natural, 24 * view.u), ratio > 0 ? view.tall / ratio : Infinity) : 0
        height: width * ratio
        source: view.picture && view.block.image ? "file://" + view.block.image : ""
        sourceSize.width: view.block.width > 0 && width > 0 ? Math.ceil(Math.min(width, view.block.width)) : 0
        asynchronous: true
    }
    Rectangle {
        anchors.centerIn: parent
        width: 80 * view.u
        height: 1
        color: view.colors.soft || "gray"
        visible: view.block.kind === "rule"
    }
}
