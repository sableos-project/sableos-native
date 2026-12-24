pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// A book, a chapter at a time. Space or a tap at the right turns the page, N
// and P go by chapter, H marks words, G and a tap in the middle show how far
// along it is, Menu has the rest. Comics and PDFs are in ComicPage.
SablePage {
    id: page

    property var app
    property string path
    property var book: null
    property int chapter: -1
    property var blocks: []
    property var marks: []
    property var notes: [] // the highlights of the whole book
    property string problem
    // Where to open it, when not where it was left.
    property var start: null
    // The word that was chosen first, and the one the choice goes to:
    // { block, from, to }, in letters.
    property var first: null
    property var last: null
    readonly property var range: {
        if (!first || !last)
            return null;
        const back = last.block < first.block || (last.block === first.block && last.from < first.from);
        const a = back ? last : first;
        const b = back ? first : last;
        return {
            block: a.block,
            from: a.from,
            to_block: b.block,
            to: Math.max(b.to, a.block === b.block ? a.to : 0)
        };
    }
    // Whether the chapter came with its words parted.
    property bool hyphens: false
    // A finger or the trackpad's button holds the word it began on.
    property bool held: false
    // Where links were followed from, the last at the end.
    property var trail: []
    property var note: null // what a link's note says: { blocks, link }
    // The block a search or the contents led to.
    property int foundBlock: -1
    // Where to be once the chapter is there: { block, part }, { id } or { end }.
    property var target: null
    property var lastPlace: ({})
    // The swipe under way: how far it went, and where in the chapter it began.
    property var swipe: null
    readonly property var colors: Reading.themes[app.look.theme]
    readonly property string ownFont: app.ownFont

    objectName: "bookPage"
    // A page scrolls and turns by the swipe; a choice of words goes step by step.
    steps: slider.open || !!range
    Component.onCompleted: app.service.ask("Open", "s", [path], json => {
        const opened = JSON.parse(json);
        page.book = opened;
        page.marks = opened.marks;
        page.notes = opened.notes || [];
        app.reading = opened.title;
        const place = page.start || opened.place;
        page.go(Math.min(place.chapter, opened.sizes.length - 1), place);
    }, error => page.problem = qsTr("This book could not be opened."))
    Component.onDestruction: if (app)
        app.reading = ""
    onStatusChanged: {
        if (status === PageStatus.Active) {
            page.forceActiveFocus();
            if (book && hyphens !== app.look.hyphens)
                load(chapter, target || place());
            else
                settle();
        } else if (status === PageStatus.Deactivating)
            keep();
    }

    function go(n, where) {
        if (!book || n < 0 || n >= book.sizes.length)
            return false;
        if (n === chapter) {
            target = where || {};
            settle();
            return true;
        }
        load(n, where);
        return true;
    }

    function load(n, where) {
        hyphens = app.look.hyphens;
        app.service.ask("Chapter", ["s", "u", "b"], [path, n, app.look.hyphens], json => {
            page.unchoose();
            page.target = where || {};
            page.chapter = n;
            page.blocks = JSON.parse(json);
            page.problem = "";
            Qt.callLater(page.settle);
        }, () => page.problem = qsTr("This chapter could not be read."));
    }

    // To a part of the whole, as the slider has it.
    function goTo(progress) {
        const at = Reading.locate(book.sizes, progress);
        go(at.chapter, {
            within: at.within
        });
    }

    // To the target: its block at the top of the page.
    function settle() {
        if (!target)
            return;
        const where = target;
        // Before the page is in place its size can still change.
        if (status === PageStatus.Active)
            target = null;
        foundBlock = where.found ? where.block : -1;
        list.forceLayout();
        let block = where.block || 0;
        if (where.id)
            block = Math.max(0, blocks.findIndex(b => (b.ids || []).includes(where.id)));
        if (where.within !== undefined)
            block = Math.floor(where.within * blocks.length);
        if (where.end || where.within >= 1)
            return toEnd();
        if (block === 0 && !where.part)
            return list.positionViewAtBeginning();
        list.positionViewAtIndex(Math.min(block, blocks.length - 1), ListView.Beginning);
        const item = list.itemAtIndex(block);
        if (item && where.part)
            list.contentY = Math.min(item.y + item.height * where.part, list.lowest);
    }

    // Blocks are measured as they come into sight, which moves the end.
    function toEnd() {
        for (let i = 0; i < 5; i++) {
            list.positionViewAtEnd();
            list.forceLayout();
        }
    }

    // The block at the top of the page, and how far into it.
    function place() {
        const y = list.contentY + 2;
        const block = list.indexAt(1, y);
        // On its way out the page shows nothing: where it was still holds.
        if (block < 0 && lastPlace.chapter === chapter)
            return lastPlace;
        const item = list.itemAtIndex(block);
        return {
            chapter: Math.max(0, chapter),
            block: Math.max(0, block),
            part: item && item.height > 0 ? Math.max(0, Math.min(0.999, (y - item.y) / item.height)) : 0
        };
    }

    function progress() {
        if (!book)
            return 0;
        const at = place();
        const within = list.atYEnd ? 1 : blocks.length ? (at.block + at.part) / blocks.length : 0;
        return Reading.progress(book.sizes, at.chapter, within);
    }

    function keep() {
        if (book && chapter >= 0 && !target)
            app.service.ask("SetPlace", ["s", "s", "d"], [path, JSON.stringify(place()), progress()]);
    }

    // The top of the line that lies across `y`, or `y` where none does.
    function lineTop(y) {
        const item = list.itemAt(1, y);
        return item ? item.y + item.lineTop(y - item.y) : y;
    }

    function moveTo(y) {
        list.contentY = Math.max(list.originY, Math.min(list.lowest, y));
        return true;
    }

    // One page on or back, starting with the line that was cut; at the
    // chapter's end, into the next.
    function turn(by) {
        if (by > 0 ? list.atYEnd : list.atYBeginning)
            return go(chapter + by, by > 0 ? {} : {
                end: true
            });
        if (by > 0) {
            const next = lineTop(list.contentY + list.height - 1);
            return moveTo(next > list.contentY + list.height / 2 ? next : list.contentY + list.height);
        }
        // What is at the top now is the first thing under the page before.
        const back = lineTop(list.contentY - list.height);
        const item = list.itemAt(1, back + 1);
        return moveTo(back < list.contentY - list.height && item ? item.y + item.lineAfter(back + 1 - item.y) : back);
    }

    function scroll(by) {
        if (by > 0 ? list.atYEnd : list.atYBeginning)
            return turn(by);
        const to = list.contentY + by * 60 * u;
        return moveTo(by < 0 && to < list.originY + 60 * u ? list.originY : lineTop(to));
    }

    // A swipe that starts at the chapter's end and goes on is into the next,
    // and one over its start into the one before; one chapter a swipe.
    function pull(starts, by) {
        if (starts)
            swipe = {
                far: 0,
                end: list.atYEnd,
                start: list.atYBeginning
            };
        if (!swipe)
            return;
        swipe.far += by;
        const on = swipe.far > 60 * u && swipe.end;
        if (on || (swipe.far < -60 * u && swipe.start)) {
            swipe = null;
            // What is left of the swipe does not run on into the new page.
            list.interactive = false;
            go(chapter + (on ? 1 : -1), on ? {} : {
                end: true
            });
        }
    }

    function letGo() {
        swipe = null;
        list.interactive = true;
        if (held) {
            held = false;
            act();
        }
    }

    // The choice goes to the word under the finger.
    function stretch(scene) {
        const at = list.mapFromItem(null, scene);
        wordAt(at.x, at.y, true);
    }

    function restyle(key, value) {
        const at = place();
        app.setLook(key, value);
        target = at;
        Qt.callLater(settle);
    }

    readonly property int markHere: {
        list.contentY;
        const at = place();
        return marks.findIndex(m => m.chapter === at.chapter && m.block === at.block);
    }

    function mark() {
        const at = place();
        const words = Reading.bare((blocks[at.block] || {}).text || "");
        const next = markHere >= 0 ? marks.filter((m, i) => i !== markHere) : marks.concat([Object.assign(at, {
                text: words.slice(0, 120)
            })]).sort((a, b) => a.chapter - b.chapter || a.block - b.block);
        setMarks(next);
    }

    function setMarks(next) {
        marks = next;
        app.service.ask("SetMarks", ["s", "s"], [path, JSON.stringify(next)]);
    }

    function openList(view) {
        pageStack.push(Qt.resolvedUrl("PlacesPage.qml"), {
            reader: page,
            view: view
        });
    }

    // The dictionary, with the words on the page at hand.
    function lookUp(word) {
        pageStack.push(Qt.resolvedUrl("LookupPage.qml"), {
            app: app,
            word: word || "",
            near: Reading.wordsOf(shown())
        });
    }

    // The blocks on the page now.
    function shown() {
        const end = list.indexAt(1, list.contentY + list.height - 2);
        return blocks.slice(place().block, end < 0 ? undefined : end + 1);
    }

    function openLooks() {
        // What is at the top now is so again once it looks otherwise.
        target = place();
        pageStack.push(Qt.resolvedUrl("LooksPage.qml"), {
            app: app,
            blocks: shown().filter(b => b.kind !== "image" && b.kind !== "rule")
        });
    }

    // What of a block is highlighted.
    function marksIn(n, long) {
        return notes.filter(m => m.chapter === chapter).map(m => {
            const part = Reading.within(m, n, long);
            return part ? {
                from: part[0],
                to: part[1],
                kind: m.kind,
                note: m.note
            } : null;
        }).filter(m => m);
    }

    function setNotes(next) {
        notes = next.slice().sort((a, b) => a.chapter - b.chapter || a.block - b.block || a.from - b.from);
        app.service.ask("SetNotes", ["s", "s"], [path, JSON.stringify(notes)], () => app.refresh());
    }

    // The highlight at a letter of a block, the shortest where two lie.
    function noteAt(block, letter) {
        return notes.filter(m => m.chapter === chapter && (m.block < block || (m.block === block && m.from <= letter)) && (m.to_block > block || (m.to_block === block && m.to > letter))).sort((a, b) => a.text.length - b.text.length)[0] || null;
    }

    function choose(block, word, on) {
        const at = Object.assign({
            block: block
        }, word);
        if (!on)
            first = at;
        last = at;
        return true;
    }

    function unchoose() {
        first = null;
        last = null;
    }

    // The word at a point on the page. With `on` the choice goes up to it.
    function wordAt(x, y, on) {
        const n = list.indexAt(1, y + list.contentY);
        const item = list.itemAtIndex(n);
        const word = item && item.wordAt(x, y + list.contentY - item.y);
        return !!word && choose(n, word, on);
    }

    // From the keyboard: the first word on the page.
    function startChoosing() {
        for (let n = place().block; n < blocks.length; n++) {
            const item = list.itemAtIndex(n);
            if (!item)
                return false;
            if (!item.hasWords || item.y + item.height < list.contentY)
                continue;
            const word = item.wordAt(0, Math.max(0, list.contentY - item.y) + item.size) || item.wordBy(0, 1);
            if (word)
                return choose(n, word);
        }
        return false;
    }

    // The next word on or back, in the next block where this one ends.
    function stepWord(by, on) {
        let n = last.block;
        let from = by > 0 ? last.to : last.from - 1;
        while (n >= 0 && n < blocks.length) {
            let item = list.itemAtIndex(n);
            if (!item) {
                list.positionViewAtIndex(n, ListView.Contain);
                list.forceLayout();
                item = list.itemAtIndex(n);
            }
            if (!item)
                return true;
            const word = item.hasWords ? item.wordBy(from === null ? (by > 0 ? 0 : item.plain.length - 1) : from, by) : null;
            if (word) {
                choose(n, word, on);
                return reveal();
            }
            n += by;
            from = null;
        }
        return true;
    }

    // The word above or below.
    function stepLine(by, on) {
        const item = list.itemAtIndex(last.block);
        if (!item)
            return true;
        const at = item.rectangle(last.from);
        let y = item.y + at.y + at.height / 2;
        for (let i = 0; i < 60; i++) {
            y += by * at.height / 3;
            const next = list.itemAt(1, y);
            if (!next)
                break;
            const word = next.wordAt(at.x + 2, y - next.y);
            const n = list.indexAt(1, y);
            if (word && (n !== last.block || Math.abs(next.rectangle(word.from).y - at.y) > at.height / 2)) {
                choose(n, word, on);
                return reveal();
            }
        }
        return stepWord(by, on);
    }

    // The word the choice goes to, on the page.
    function reveal() {
        const item = list.itemAtIndex(last.block);
        if (!item)
            return true;
        const at = item.rectangle(last.from);
        const y = item.y + at.y;
        if (y < list.contentY)
            moveTo(lineTop(y - list.height / 2));
        else if (y + at.height > list.contentY + list.height)
            moveTo(lineTop(y - list.height / 2));
        return true;
    }

    // What to do with the words chosen.
    function act() {
        const words = Reading.textOf(range, blocks);
        const on = noteAt(range.block, range.from);
        menu.show(words.replace(/\s+/g, " "), [
            {
                icon: "dictionary",
                name: qsTr("Look up"),
                key: "D",
                act: () => lookUpChosen()
            }
        ].concat(on ? [] : [
            {
                icon: "tag",
                name: qsTr("Highlight"),
                key: "H",
                act: () => pickKind(null)
            },
            {
                icon: "note",
                name: qsTr("Highlight with a note"),
                key: "N",
                act: () => writeNote(null)
            }
        ], [
            {
                icon: "copy",
                name: qsTr("Copy"),
                key: "C",
                act: copy
            }
        ], on ? noteItems(on) : []));
    }

    function lookUpChosen() {
        const words = Reading.textOf(range, blocks);
        unchoose();
        lookUp(words);
    }

    function copy() {
        Clipboard.text = Reading.textOf(range, blocks);
        unchoose();
    }

    // What can be done with a highlight there is.
    function noteItems(on) {
        return [
            {
                icon: "tag",
                name: qsTr("Kind: %1").arg(Reading.kindOf(on.kind).name),
                act: () => pickKind(on)
            },
            {
                icon: "note",
                name: on.note ? qsTr("Change the note") : qsTr("Add a note"),
                act: () => writeNote(on)
            },
            {
                icon: "delete",
                name: qsTr("Take the highlight off"),
                act: () => {
                    unchoose();
                    setNotes(notes.filter(m => m !== on));
                }
            }
        ];
    }

    function openNote(on) {
        menu.show(on.note || on.text.replace(/\s+/g, " "), noteItems(on).concat([
            {
                icon: "copy",
                name: qsTr("Copy"),
                act: () => Clipboard.text = on.text
            }
        ]));
    }

    // One of the kinds, for what is chosen or for a highlight there is.
    function pickKind(on) {
        menu.show(qsTr("Highlight as"), Reading.kinds.map(kind => ({
                    icon: "tag",
                    name: kind.name,
                    act: () => on ? change(on, {
                            kind: kind.id
                        }) : add(kind.id, "")
                })));
        if (on)
            menu.current = Reading.kinds.indexOf(Reading.kindOf(on.kind));
    }

    function change(on, by) {
        setNotes(notes.map(m => m === on ? Object.assign({}, m, by) : m));
    }

    function add(kind, note) {
        setNotes(notes.concat([Object.assign({
                chapter: chapter,
                text: Reading.textOf(range, blocks),
                kind: kind,
                note: note,
                made: Math.floor(Date.now() / 1000)
            }, range)]));
        unchoose();
    }

    function writeNote(on) {
        pageStack.push(Qt.resolvedUrl("NotePage.qml"), {
            quote: on ? on.text : Reading.textOf(range, blocks),
            text: on ? on.note : "",
            done: text => on ? change(on, {
                    note: text
                }) : add("general", text)
        });
    }

    // To where a link leads; a note is shown here.
    function follow(link) {
        const to = Reading.leads(link);
        if (!to)
            return;
        if (to.web) {
            Qt.openUrlExternally(to.web);
            return;
        }
        if (to.note)
            app.service.ask("Note", ["s", "u", "s"], [path, to.chapter, to.id], json => page.note = {
                    blocks: JSON.parse(json),
                    to: to
                }, () => leave(to));
        else
            leave(to);
    }

    function leave(to) {
        note = null;
        trail = trail.concat([place()]).slice(-20);
        go(to.chapter, {
            id: to.id
        });
    }

    function comeBack() {
        if (trail.length === 0)
            return;
        const at = trail[trail.length - 1];
        trail = trail.slice(0, -1);
        go(at.chapter, at);
    }

    // The links on the page, for the keyboard.
    function openLinks() {
        const links = shown().reduce((all, block) => all.concat(Reading.links(block)), []).filter(Reading.leads);
        menu.show(links.length > 0 ? qsTr("Notes and links on this page") : qsTr("No notes or links on this page"), links.slice(0, 60).map(link => ({
                    icon: link.to.startsWith("http") ? "world" : Reading.leads(link).note ? "note" : "link",
                    name: link.text || link.to,
                    act: () => follow(link)
                })).concat(links.length > 0 ? [] : [
            {
                icon: "close",
                name: qsTr("Close"),
                act: () => {}
            }
        ]));
    }

    // A tap: on a link or a highlight, or back, on, or the slider.
    function tapped(x, y) {
        if (range)
            return unchoose();
        const n = list.indexAt(1, y + list.contentY);
        const item = list.itemAtIndex(n);
        if (item) {
            const inner = y + list.contentY - item.y;
            const to = item.linkAt(x, inner);
            if (to !== "")
                return follow(Reading.links(item.block).find(l => l.to === to) || {
                    to: to,
                    text: ""
                });
            const word = item.wordAt(x, inner);
            const on = word && noteAt(n, word.from);
            if (on)
                return openNote(on);
        }
        if (x < list.width * 0.3)
            turn(-1);
        else if (x > list.width * 0.7)
            turn(1);
        else
            slider.show();
    }

    function openMenu() {
        menu.show(book ? book.title : "", [trail.length > 0 ? {
                icon: "undo",
                name: qsTr("Back to where you were"),
                key: "U",
                act: comeBack
            } : null,
            {
                icon: "contents",
                name: qsTr("Contents"),
                key: "C",
                act: () => openList("contents")
            },
            {
                icon: "bookmark",
                name: markHere >= 0 ? qsTr("Take the bookmark off") : qsTr("Bookmark this page"),
                key: "M",
                act: mark
            },
            {
                icon: "tag",
                name: qsTr("Highlight words"),
                key: "H",
                act: startChoosing
            },
            {
                icon: "place",
                name: qsTr("Bookmarks and highlights"),
                key: "A",
                act: () => openList(marks.length === 0 && notes.length > 0 ? "notes" : "marks")
            },
            {
                icon: "search",
                name: qsTr("Search in the book"),
                key: "S",
                act: () => openList("search")
            },
            {
                icon: "dictionary",
                name: qsTr("Look up a word"),
                key: "D",
                act: () => lookUp("")
            },
            {
                icon: "text-size",
                name: qsTr("How it looks"),
                key: "L",
                act: openLooks
            },
            {
                icon: "percent",
                name: qsTr("Go to another part"),
                key: "G",
                act: () => slider.show()
            },
            {
                icon: "note",
                name: qsTr("Notes and links here"),
                key: "F",
                act: openLinks
            },
            {
                icon: "next",
                name: qsTr("Next chapter"),
                key: "N",
                act: () => go(chapter + 1)
            },
            {
                icon: "books",
                name: qsTr("All books"),
                act: () => pageStack.pop()
            }
        ]);
    }

    // While words are being chosen the keys are for that.
    function choosing(event) {
        const on = (event.modifiers & Qt.ShiftModifier) !== 0;
        switch (event.key) {
        case Qt.Key_Right:
            return stepWord(1, on);
        case Qt.Key_Left:
            return stepWord(-1, on);
        case Qt.Key_Down:
            return stepLine(1, on);
        case Qt.Key_Up:
            return stepLine(-1, on);
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Menu:
            act();
            break;
        case Qt.Key_D:
            lookUpChosen();
            break;
        case Qt.Key_H:
            pickKind(noteAt(range.block, range.from));
            break;
        case Qt.Key_N:
            writeNote(noteAt(range.block, range.from));
            break;
        case Qt.Key_C:
            copy();
            break;
        case Qt.Key_Shift:
            return false;
        default:
            unchoose();
        }
        return true;
    }

    keyed: event => {
        if (note) {
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Up)
                noteView.scroll(event.key === Qt.Key_Down ? 1 : -1);
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                leave(note.to);
            else
                note = null;
            return true;
        }
        if (range)
            return choosing(event);
        switch (event.key) {
        case Qt.Key_Space:
            turn(event.modifiers & Qt.ShiftModifier ? -1 : 1);
            return true;
        case Qt.Key_Right:
            turn(1);
            return true;
        case Qt.Key_Left:
            turn(-1);
            return true;
        case Qt.Key_PageDown:
        case Qt.Key_Return:
        case Qt.Key_Enter:
            turn(1);
            return true;
        case Qt.Key_PageUp:
            turn(-1);
            return true;
        case Qt.Key_Down:
            scroll(1);
            return true;
        case Qt.Key_Up:
            scroll(-1);
            return true;
        case Qt.Key_Menu:
            openMenu();
            return true;
        }
        if (event.modifiers & Qt.ControlModifier)
            return false;
        switch (event.key) {
        case Qt.Key_N:
            go(chapter + 1);
            return true;
        case Qt.Key_P:
            go(chapter - 1);
            return true;
        case Qt.Key_T:
            list.positionViewAtBeginning();
            return true;
        case Qt.Key_B:
            toEnd();
            return true;
        case Qt.Key_D:
            lookUp("");
            return true;
        case Qt.Key_M:
            mark();
            return true;
        case Qt.Key_I:
        case Qt.Key_O:
            restyle("size", Reading.step(Reading.sizes, app.look.size, event.key === Qt.Key_I ? 1 : -1));
            return true;
        case Qt.Key_C:
        case Qt.Key_S:
            openList(event.key === Qt.Key_C ? "contents" : "search");
            return true;
        case Qt.Key_A:
            openList("notes");
            return true;
        case Qt.Key_H:
            startChoosing();
            return true;
        case Qt.Key_F:
            openLinks();
            return true;
        case Qt.Key_G:
            slider.show();
            return true;
        case Qt.Key_U:
            comeBack();
            return true;
        case Qt.Key_L:
            openLooks();
            return true;
        }
        return false;
    }

    Rectangle {
        anchors.fill: parent
        color: page.colors.paper
    }
    ListView {
        id: list

        readonly property real lowest: Math.max(originY, originY + contentHeight - height)

        objectName: "text"
        anchors {
            top: parent.top
            bottom: foot.top
        }
        width: parent.width
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        cacheBuffer: 2 * height
        keyNavigationEnabled: false
        model: page.blocks
        header: Item {
            width: 1
            height: 14 * page.u
        }
        onMovementEnded: later.restart()
        onContentYChanged: {
            page.lastPlace = page.place();
            later.restart();
        }

        delegate: BlockView {
            required property var modelData
            required property int index

            width: list.width
            u: page.u
            block: modelData
            look: page.app.look
            colors: page.colors
            ownFont: page.ownFont
            found: index === page.foundBlock
            tall: list.height - 40 * page.u
            marks: page.marksIn(index, plain.length)
            chosen: Reading.within(page.range, index, plain.length)
        }

        // The trackpad, whose swipes have a beginning and an end; a mouse
        // wheel's have not, and end with a pause.
        WheelHandler {
            target: null
            acceptedDevices: PointerDevice.AllDevices
            blocking: false
            onWheel: event => {
                const phased = event.phase !== Qt.NoScrollPhase;
                if (event.phase === Qt.ScrollEnd) {
                    pause.stop();
                    return page.letGo();
                }
                page.pull(phased ? event.phase === Qt.ScrollBegin : !pause.running, -(event.pixelDelta.y || event.angleDelta.y / 2));
                pause.restart();
            }
        }
        Timer {
            id: pause

            interval: 300
            onTriggered: page.letGo()
        }
        // A finger.
        PointHandler {
            property real y0
            property real y1

            acceptedDevices: PointerDevice.TouchScreen
            onPointChanged: {
                if (!active)
                    return;
                y1 = point.scenePosition.y;
                if (page.held)
                    page.stretch(point.scenePosition);
            }
            onActiveChanged: {
                if (active) {
                    y0 = y1 = point.scenePosition.y;
                    return page.pull(true, 0);
                }
                if (!page.held)
                    page.pull(false, y0 - y1);
                page.letGo();
            }
        }
        TapHandler {
            onTapped: point => {
                const at = list.mapFromGlobal(point.globalPosition);
                page.tapped(at.x, at.y);
            }
            // Held, the word there, and more as the finger goes on.
            onLongPressed: {
                const at = list.mapFromItem(null, point.scenePosition);
                page.held = page.wordAt(at.x, at.y);
                if (page.held)
                    list.interactive = false;
                else
                    page.openMenu();
            }
        }
        // The trackpad's button; a finger is seen to above.
        PointHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onPointChanged: if (active && page.held)
                page.stretch(point.scenePosition)
            onActiveChanged: if (!active && page.held)
                page.letGo()
        }
    }
    // A line that does not fit is left for the next page.
    Rectangle {
        readonly property real cut: {
            const edge = list.contentY + list.height;
            list.contentHeight;
            return list.moving || list.atYEnd ? 0 : Math.max(0, edge - page.lineTop(edge));
        }

        objectName: "cut"
        anchors.bottom: foot.top
        width: parent.width
        height: cut
        color: page.colors.paper
    }
    Timer {
        id: later

        interval: 1500
        onTriggered: page.keep()
    }
    Connections {
        target: Qt.application
        function onStateChanged() {
            if (Application.state !== Qt.ApplicationActive)
                page.keep();
        }
    }
    EmptyNote {
        u: page.u
        visible: page.problem !== ""
        title: page.problem
        text: qsTr("Back returns to the books.")
    }
    Item {
        id: foot

        anchors.bottom: parent.bottom
        width: parent.width
        height: 24 * page.u

        Rectangle {
            width: parent.width
            height: 1
            color: page.colors.line
        }
        Text {
            objectName: "where"
            x: 20 * page.u
            width: parent.width - far.width - 3 * x
            anchors.verticalCenter: parent.verticalCenter
            text: {
                if (!page.book || page.chapter < 0)
                    return "";
                const at = Reading.heading(page.book.contents, page.chapter);
                return at >= 0 ? page.book.contents[at].title : page.book.title;
            }
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: page.colors.soft
            font.family: Theme.fontFamily
            font.pixelSize: 12 * page.u
        }
        Row {
            id: far

            anchors {
                right: parent.right
                rightMargin: 20 * page.u
                verticalCenter: parent.verticalCenter
            }
            spacing: 6 * page.u

            SableIcon {
                objectName: "marked"
                anchors.verticalCenter: parent.verticalCenter
                visible: page.markHere >= 0
                name: "bookmark"
                size: 15 * page.u
                color: Look.accent
            }
            Text {
                objectName: "progress"
                text: {
                    list.contentY;
                    list.atYEnd;
                    return page.chapter >= 0 ? Reading.percent(page.progress()) : "";
                }
                color: page.colors.soft
                font.family: Theme.fontFamily
                font.pixelSize: 12 * page.u
            }
        }
    }
    // How far along the book is, to go elsewhere.
    PartBar {
        id: slider

        objectName: "slider"
        u: page.u
        at: slider.open && page.book ? page.progress() : 0
        title: page.book ? page.book.title : ""
        step: 0.01
        told: part => {
            if (!page.book)
                return "";
            const at = Reading.heading(page.book.contents, Reading.locate(page.book.sizes, part).chapter);
            return Reading.percent(part) + (at >= 0 ? " \u00B7 " + page.book.contents[at].title : ""); // i18n: literal
        }
        actions: [
            {
                id: "contents",
                icon: "contents",
                name: qsTr("Contents")
            },
            {
                id: "marks",
                icon: "bookmark",
                name: page.markHere >= 0 ? qsTr("Marked") : qsTr("Bookmark"),
                on: page.markHere >= 0
            },
            {
                id: "search",
                icon: "search",
                name: qsTr("Search")
            },
            {
                id: "looks",
                icon: "text-size",
                name: qsTr("Looks")
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("Menu")
            }
        ]
        onWent: part => page.goTo(part)
        onPicked: id => {
            slider.close();
            switch (id) {
            case "marks":
                return page.mark();
            case "looks":
                return page.openLooks();
            case "menu":
                return page.openMenu();
            }
            page.openList(id);
        }
    }
    // A note, over the foot of the page.
    Item {
        id: noteView

        function scroll(by) {
            noteText.contentY = Math.max(0, Math.min(noteText.contentHeight - noteText.height, noteText.contentY + by * 60 * page.u));
        }

        objectName: "note"
        anchors.fill: parent
        visible: page.note !== null
        z: 50

        MouseArea {
            anchors.fill: parent
            onClicked: page.note = null
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: noteText.height + 58 * page.u
            color: page.colors.paper

            MouseArea {
                anchors.fill: parent
            }
            Rectangle {
                width: parent.width
                height: 2 * page.u
                color: Look.accent
            }
            Flickable {
                id: noteText

                y: 14 * page.u
                width: parent.width
                height: Math.min(contentHeight, page.height * 0.6)
                contentHeight: noteBlocks.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: noteBlocks

                    width: parent.width

                    Repeater {
                        model: page.note ? page.note.blocks : []

                        BlockView {
                            required property var modelData

                            width: noteBlocks.width
                            u: page.u * 0.9
                            block: modelData
                            look: page.app.look
                            colors: page.colors
                            ownFont: page.ownFont
                        }
                    }
                }
            }
            MouseArea {
                objectName: "noteGo"
                anchors.bottom: parent.bottom
                width: parent.width
                height: 40 * page.u
                onClicked: page.leave(page.note.to)

                Text {
                    anchors.centerIn: parent
                    text: qsTr("Enter go there \u00B7 Back stay here")
                    color: page.colors.soft
                    font.family: Theme.fontFamily
                    font.pixelSize: 13 * page.u
                }
            }
        }
    }
}
