import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "../Reading.js" as Reading

// Reader at the Zinwa Q25's app size, over a book in memory.
TestCase {
    id: suite

    name: "Reader"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots
    // What sabled answered for real books, for those pictures.
    property var real: null

    function initTestCase() {
        if (shots === "")
            return;
        const request = new XMLHttpRequest();
        request.open("GET", "file://" + shots + "/books.json", false);
        request.send();
        real = JSON.parse(request.responseText);
    }

    component Shelf: QtObject {
        property var books: [
            {
                path: "/b/tale.epub",
                title: "A Tale",
                author: "Ann Author",
                cover: "",
                fault: "",
                progress: 0,
                opened: 0
            },
            {
                path: "/b/whale.epub",
                title: "The Whale",
                author: "Herman",
                cover: "",
                fault: "",
                progress: 0.4,
                opened: 50
            },
            {
                path: "/b/bad.epub",
                title: "Broken",
                author: "",
                cover: "",
                fault: "no",
                progress: 0,
                opened: 0
            }
        ]
        property var place: ({
                chapter: 0,
                block: 0,
                part: 0
            })
        property var marks: []
        property real progress: 0
        property bool paged: false
        property var notes: []
        property string view: ""
        property string asked
        property int parts: 0

        // The first chapter is a cover, as in most shops' books.
        property bool covered: false

        function text(n) {
            if (covered && n === 0)
                return [
                    {
                        kind: "image",
                        image: "/no/such/cover.jpg",
                        width: 1482,
                        height: 2304
                    }
                ];
            const blocks = [
                {
                    kind: "title",
                    text: "Chapter " + (n + 1)
                }
            ];
            for (let i = 0; i < 40; i++)
                blocks.push({
                    kind: "text",
                    text: "Paragraph " + i + " of <i>chapter</i> " + (n + 1) + ". " + (i === 1 ? 'See <a href="book:1:mid">the middle</a> and <a href="note:book:2:n1">1</a>. ' : "") + "It goes on for some time. ".repeat(6),
                    ids: i === 20 ? ["mid"] : []
                });
            return blocks;
        }

        property var chosen: []

        function look(path) {
            const row = (path, folder) => ({
                        name: path.split("/").pop(),
                        path: path,
                        folder: folder,
                        chosen: chosen.includes(path),
                        listed: path === "/home/user/Documents" || chosen.some(c => path.startsWith(c))
                    });
            const inside = {
                "": [["/home/user", true], ["/run/media/user/CARD", true]],
                "/home/user": [["/home/user/Comics", true], ["/home/user/Documents", true]],
                "/home/user/Comics": [["/home/user/Comics/Old ones", true], ["/home/user/Comics/copy.cbz", false], ["/home/user/Comics/Harbour 1.cbr", false]]
            };
            return Object.assign(row(path, true), {
                whole: path.split("/").length > 3,
                rows: inside[path].map(r => row(r[0], r[1])),
                added: path === "" ? chosen.map(p => row(p, !/\.cb/.test(p))) : []
            });
        }

        function ask(method, types, values, done, failed) {
            const answer = value => (done || (() => {}))(value);
            switch (method) {
            case "Look":
                return answer(JSON.stringify(look(values[0])));
            case "Add":
                if (/copy/.test(values[0]))
                    return failed("E", "A Tale is in Reader already");
                chosen = chosen.concat(values[0]);
                return answer();
            case "Remove":
                chosen = chosen.filter(p => p !== values[0]);
                return answer();
            case "List":
                return answer(JSON.stringify(books));
            case "Open":
                return answer(JSON.stringify({
                    title: "A Tale",
                    author: "Ann Author",
                    paged: paged,
                    contents: paged ? [] : [
                        {
                            title: "Chapter 1",
                            chapter: 0,
                            id: "",
                            depth: 0
                        },
                        {
                            title: "The middle",
                            chapter: 1,
                            id: "mid",
                            depth: 1
                        }
                    ],
                    sizes: [100, 100, 200],
                    place: place,
                    marks: marks,
                    notes: notes,
                    view: view
                }));
            case "Note":
                return answer(JSON.stringify([
                    {
                        kind: "text",
                        text: "What the note says."
                    }
                ]));
            case "SetNotes":
                notes = JSON.parse(values[1]);
                books = books.map(b => b.path === values[0] ? Object.assign({}, b, {
                        notes: notes
                    }) : b);
                return answer();
            case "SetView":
                view = values[1];
                return answer();
            case "SetRead":
            case "Delete":
                asked = method + " " + values.join(" ");
                return answer();
            case "About":
                return answer(JSON.stringify({
                    text: "Of a tale.",
                    publisher: "Pier Press",
                    published: "1901",
                    subjects: "Sea stories",
                    series: "",
                    language: "English",
                    pages: 0,
                    file: "tale.epub",
                    size: 2500000,
                    folder: "Books"
                }));
            case "Fonts":
                return answer("[]");
            case "Chapter":
                return answer(JSON.stringify(paged ? [
                    {
                        kind: "image",
                        image: "",
                        width: 700,
                        height: 1000
                    }
                ] : text(values[1])));
            case "SetPlace":
                place = JSON.parse(values[1]);
                progress = values[2];
                return answer();
            case "SetMarks":
                marks = JSON.parse(values[1]);
                return answer();
            case "Words":
                return answer(JSON.stringify(["chapel", "chapter", "chapters"].filter(w => w.startsWith(values[0].toLowerCase()))));
            case "Define":
                return answer(JSON.stringify(values[0] === "Zz" ? {
                    word: "",
                    senses: []
                } : {
                    word: "chapter",
                    senses: [
                        {
                            kind: "noun",
                            meaning: "a subdivision of a written work; usually numbered and titled",
                            examples: ["he read a chapter every night before falling asleep"],
                            same: []
                        },
                        {
                            kind: "noun",
                            meaning: "any distinct period in history or in a person's life",
                            examples: ["the industrial revolution opened a new chapter in British history"],
                            same: ["phase"]
                        }
                    ]
                }));
            case "Catalog":
            case "SearchCatalog":
                asked = method + " " + values.join(" ");
                if (/broken/.test(asked))
                    return failed("E", "this is not a catalog");
                if (/2701/.test(asked))
                    return answer(JSON.stringify({
                        title: "The Whale by Herman",
                        search: "",
                        next: "",
                        entries: [
                            {
                                title: "The Whale",
                                author: "Herman",
                                about: "",
                                cover: "",
                                page: "",
                                files: [
                                    {
                                        url: "https://pier.example/2.epub",
                                        kind: "epub"
                                    }
                                ]
                            }
                        ]
                    }));
                return answer(JSON.stringify({
                    title: "Pier Library",
                    search: "https://pier.example/search.xml",
                    next: /page=2/.test(asked) ? "" : "https://pier.example/?page=2",
                    entries: [
                        {
                            title: "Newest",
                            author: "",
                            about: "The latest books",
                            cover: "",
                            page: "https://pier.example/new",
                            files: []
                        },
                        {
                            title: "The Keeper",
                            author: "Ann Example",
                            about: "A light story, told by the one who kept the lamp.",
                            cover: "",
                            page: "",
                            files: [
                                {
                                    url: "https://pier.example/1.epub",
                                    kind: "epub"
                                },
                                {
                                    url: "https://pier.example/1.txt",
                                    kind: "txt"
                                }
                            ]
                        }
                    ]
                }));
            case "GetBook":
                asked = values.join(" ");
                return answer("/home/user/Books/The Keeper.epub");
            case "Got":
                return answer(++parts * 50);
            case "Search":
                return answer(JSON.stringify([
                    {
                        chapter: 2,
                        block: 7,
                        text: "…a <b>whale</b>…"
                    }
                ]));
            }
        }
    }
    component Real: QtObject {
        property var all
        property string path: "/sb/books/Books/moby.epub"

        function ask(method, types, values, done, failed) {
            const book = all.books[values[0]];
            if (method === "List")
                (done)(JSON.stringify(all.list));
            else if (method === "Open")
                done(JSON.stringify(book.open));
            else if (method === "Chapter")
                done(JSON.stringify(book.chapters[values[1]] || []));
            else if (method === "Search")
                done(JSON.stringify(book.search));
            else if (done)
                done();
        }
    }
    Component {
        id: readerApp

        ReaderApp {
            width: 720
            height: 604
            kept: QtObject {
                property var value: "{}"
            }
            catalogStore: QtObject {
                property var value: "[]"
            }
            service: Shelf {}
        }
    }
    Component {
        id: realApp

        ReaderApp {
            width: 720
            height: 604
            kept: QtObject {
                property var value: "{}"
            }
            service: Real {
                all: suite.real
            }
        }
    }

    function makeApp(of) {
        const app = createTemporaryObject(of || readerApp, suite);
        onPage(app, "shelfPage").forceActiveFocus();
        return app;
    }

    function onPage(app, name) {
        tryVerify(() => app.pageStack.currentPage && app.pageStack.currentPage.objectName === name && app.pageStack.currentPage.status === PageStatus.Active && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function shot(app, name) {
        wait(400);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    // One only for a look at it.
    function picture(app, name) {
        if (shots !== "")
            shot(app, name);
    }

    // The page over `before`, once it is there.
    function nextPage(app, before) {
        tryVerify(() => app.pageStack.currentPage !== before && app.pageStack.currentPage.status === PageStatus.Active && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function openTale(app) {
        app.pageStack.currentPage.open(app.books[0]);
        const page = onPage(app, "bookPage");
        tryCompare(findChild(page, "text"), "count", 41);
        wait(50);
        return page;
    }

    function test_theShelfShowsWhatIsBegunFirst() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        compare(page.shown, "reading");
        compare(page.books.map(b => b.title), ["The Whale"]);
        keyClick(Qt.Key_Right);
        compare(page.books.map(b => b.title), ["The Whale", "Broken", "A Tale"]);
        keyClick(Qt.Key_Left);
        for (const c of "ann")
            keyClick(c);
        compare(page.books.map(b => b.title), ["A Tale"]);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        const book = onPage(app, "bookPage");
        compare(book.path, "/b/tale.epub");
        compare(app.reading, "A Tale");
    }

    function test_booksAreAddedFromAnotherFolder() {
        const app = makeApp();
        const shelf = app.pageStack.currentPage;
        shelf.pick("add");
        const top = onPage(app, "folderPicker");
        compare(top.rows.map(r => r.name), ["Phone", "CARD"]);
        verify(!top.canAdd);
        keyClick(Qt.Key_Return);
        const home = nextPage(app, top);
        verify(!home.canAdd);
        // What the shelf has anyway stays.
        home.toggle(home.rows[1]);
        verify(home.problem !== "");
        compare(app.service.chosen, []);
        keyClick(Qt.Key_Return);
        const comics = nextPage(app, home);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(comics.problem, "A Tale is in Reader already");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(app.service.chosen, ["/home/user/Comics/Harbour 1.cbr"]);
        compare(comics.problem, "");
        picture(app, "reader-add-books");
        keyClick(Qt.Key_Return);
        compare(app.service.chosen, []);
        keyClick(Qt.Key_A);
        compare(app.service.chosen, ["/home/user/Comics"]);
        verify(comics.seen.chosen);
        app.pageStack.pop(top);
        tryCompare(top, "status", PageStatus.Active);
        compare(top.rows.map(r => r.name), ["Phone", "CARD", "Comics"]);
        picture(app, "reader-added-books");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_D);
        compare(app.service.chosen, []);
    }

    function test_comicsAreListedByThemselves() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const comic = (n, opened) => ({
                    path: "/b/Harbour " + n + ".cbz",
                    title: "Harbour " + n,
                    author: "",
                    cover: "",
                    fault: "",
                    progress: opened > 0 ? 0.5 : 0,
                    opened: opened,
                    added: n
                });
        app.books = app.books.concat([comic(1, 0), comic(2, 60), comic(3, 90), comic(4, 0)]);
        compare(page.shown, "reading");
        compare(page.books.map(b => b.title), ["The Whale"]);
        keyClick(Qt.Key_Right);
        verify(!page.books.some(b => /Harbour/.test(b.title)));
        keyClick(Qt.Key_Right);
        compare(page.shown, "comics");
        // The last opened first, then the newest.
        compare(page.books.map(b => b.title), ["Harbour 3", "Harbour 2", "Harbour 4", "Harbour 1"]);
        picture(app, "reader-comics");
        for (const c of "2")
            keyClick(c);
        compare(page.books.map(b => b.title), ["Harbour 2"]);
    }

    function test_theBookLastOpenedIsOnTop() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const book = (n, opened) => ({
                    path: "/b/" + n + ".epub",
                    title: "Book " + n,
                    author: "",
                    cover: "",
                    fault: "",
                    progress: 0.5,
                    opened: opened
                });
        app.service.books = Array.from({
            length: 20
        }, (_, i) => book(i, 100 - i));
        app.refresh();
        const list = findChild(page, "books");
        tryCompare(list, "count", 20);
        for (let i = 0; i < 12; i++)
            keyClick(Qt.Key_Down);
        tryVerify(() => list.contentY > 0);
        const title = page.books[list.currentIndex].title;
        keyClick(Qt.Key_Return);
        onPage(app, "bookPage");
        app.service.books = app.service.books.map(b => b.title === title ? Object.assign({}, b, {
                opened: 500
            }) : b);
        app.pageStack.pop();
        onPage(app, "shelfPage");
        compare(page.books[0].title, title);
        tryCompare(list, "currentIndex", 0);
        tryVerify(() => list.atYBeginning);
        verify(list.currentItem.activeFocus);
    }

    function test_aBookOfOnesOwnIsNotTakenAgain() {
        const books = [
            {
                title: "Moby Dick; Or, The Whale",
                author: "Herman Melville",
                path: "/b"
            }
        ];
        const offer = (title, author) => Reading.owned(books, {
                title: title,
                author: author
            });
        compare(offer("Moby Dick; or, the Whale", "Melville, Herman, 1819-1891").path, "/b");
        compare(offer("Moby Dick; or, the Whale", ""), null);
        compare(offer("Moby Dick; or, the Whale", "Ann"), null);
        compare(offer("Typee", "Melville, Herman"), null);
        // Taken from there, whoever the file says wrote it.
        books[0].path = "/home/user/Books/Omoo.epub";
        compare(offer("Omoo", "").path, "/home/user/Books/Omoo.epub");
    }

    function test_pagesTurnThroughTheBook() {
        const app = makeApp();
        const page = openTale(app);
        const list = findChild(page, "text");
        const turned = [list.contentY];
        for (let i = 0; i < 100 && page.chapter === 0; i++) {
            keyClick(Qt.Key_Space);
            wait(1);
            if (page.chapter === 0)
                turned.push(list.contentY);
        }
        compare(page.chapter, 1);
        verify(turned.length > 3);
        for (let i = 1; i < turned.length; i++)
            verify(turned[i] > turned[i - 1] && turned[i] - turned[i - 1] < list.height + 10 * page.u, turned);
        tryVerify(() => list.atYBeginning);
        // Back over the start is the end of the chapter before.
        keyClick(Qt.Key_Left);
        tryCompare(page, "chapter", 0);
        tryVerify(() => list.atYEnd);
        keyClick(Qt.Key_N);
        keyClick(Qt.Key_N);
        tryCompare(page, "chapter", 2);
        keyClick(Qt.Key_N);
        compare(page.chapter, 2);
        keyClick(Qt.Key_B);
        tryCompare(findChild(page, "progress"), "text", "100%");
    }

    function openCovered(app) {
        app.service.covered = true;
        app.pageStack.currentPage.open(app.books[0]);
        const page = onPage(app, "bookPage");
        tryCompare(page, "chapter", 0);
        wait(50);
        return page;
    }

    // The trackpad scrolls and does no more: past the cover too.
    function test_scrollingOnLeavesTheCover() {
        const app = makeApp();
        const page = openCovered(app);
        const list = findChild(page, "text");
        // Whole on the screen: nothing of it is below.
        verify(list.contentHeight <= list.height, list.contentHeight + " in " + list.height);
        for (let i = 0; i < 4 && page.chapter === 0; i++)
            mouseWheel(list, 300, 300, 0, -120);
        compare(page.chapter, 1);
        wait(50);
        // The same swipe stops there; the next one scrolls the text.
        mouseWheel(list, 300, 300, 0, -120);
        verify(list.atYBeginning);
        wait(400);
        mouseWheel(list, 300, 300, 0, -120);
        tryVerify(() => !list.atYBeginning);
        compare(page.chapter, 1);
        // Up again is the text's start, and in another swipe the cover.
        list.positionViewAtBeginning();
        wait(400);
        for (let i = 0; i < 4 && page.chapter === 1; i++)
            mouseWheel(list, 300, 300, 0, 120);
        compare(page.chapter, 0);
    }

    function swipe(page, from, to) {
        const list = findChild(page, "text");
        const touch = touchEvent(list);
        touch.press(0, list, 100, from).commit();
        for (let i = 1; i <= 8; i++) {
            wait(10);
            touch.move(0, list, 100, from + (to - from) * i / 8).commit();
        }
        touch.release(0, list, 100, to).commit();
        wait(50);
    }

    function test_aFingerLeavesTheCover() {
        const app = makeApp();
        const page = openCovered(app);
        swipe(page, 450, 100);
        compare(page.chapter, 1);
        const list = findChild(page, "text");
        verify(list.atYBeginning);
        swipe(page, 450, 300);
        tryVerify(() => !list.moving);
        compare(page.chapter, 1);
        verify(!list.atYBeginning);
        list.positionViewAtBeginning();
        swipe(page, 100, 450);
        compare(page.chapter, 0);
    }

    function tap(page, x, y) {
        const list = findChild(page, "text");
        const touch = touchEvent(list);
        touch.press(0, list, x, y).commit();
        wait(30);
        touch.release(0, list, x, y).commit();
        wait(50);
    }

    function test_aTapOpensABookAndAHeldOneChoosesAWord() {
        const app = makeApp();
        const shelf = app.pageStack.currentPage;
        tryVerify(() => app.books.length > 0);
        const row = findChild(shelf, "bookRow");
        verify(row);
        const touch = touchEvent(row);
        touch.press(0, row).commit();
        wait(30);
        touch.release(0, row).commit();
        const page = onPage(app, "bookPage");
        tryCompare(page, "chapter", 0);
        const list = findChild(page, "text");
        touch.press(0, list, 200, 300).commit();
        tryVerify(() => page.range !== null);
        verify(!page.menu.open);
        touch.release(0, list, 200, 300).commit();
        tryVerify(() => page.menu.open);
        compare(page.chapter, 0);
        picture(app, "reader-held");
    }

    function test_aTapTurnsThePage() {
        const app = makeApp();
        const page = openCovered(app);
        const list = findChild(page, "text");
        // At the right: high, low, on the picture and beside it.
        for (const at of [[540, 20], [540, 300], [700, 300], [540, list.height - 10]]) {
            page.go(0);
            tryCompare(page, "chapter", 0);
            wait(20);
            tap(page, at[0], at[1]);
            compare(page.chapter, 1, at);
        }
        for (const y of [20, 300, list.height - 10]) {
            const before = list.contentY;
            tap(page, 600, y);
            verify(list.contentY > before, y);
        }
        list.positionViewAtBeginning();
        tap(page, 100, 300);
        compare(page.chapter, 0);
        // In the middle, how far along the book is.
        tap(page, 360, 300);
        const slider = findChild(page, "slider");
        verify(slider.open);
        picture(app, "reader-slider");
        keyClick(Qt.Key_Escape);
        verify(!slider.open);
        compare(onPage(app, "bookPage"), page);
    }

    function test_thePlaceIsKept() {
        const app = makeApp();
        const page = openTale(app);
        page.go(1, {
            block: 20,
            part: 0.5
        });
        tryCompare(page, "chapter", 1);
        wait(50);
        const at = page.place();
        compare(at.block, 20);
        fuzzyCompare(at.part, 0.5, 0.05);
        app.pageStack.pop();
        onPage(app, "shelfPage");
        compare(app.service.place.block, 20);
        verify(app.service.progress > 0.25 && app.service.progress < 0.5, app.service.progress);
        // And found again, with larger letters too.
        const again = openTale(app);
        compare(again.place().block, 20);
        keyClick(Qt.Key_I);
        wait(50);
        compare(app.look.size, 20);
        compare(again.place().block, 20);
    }

    function test_contentsAndSearchLeadThere() {
        const app = makeApp();
        const page = openTale(app);
        keyClick(Qt.Key_C);
        const places = onPage(app, "placesPage");
        compare(places.rows.length, 2);
        compare(findChild(places, "places").currentIndex, 0);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        onPage(app, "bookPage");
        tryCompare(page, "chapter", 1);
        wait(50);
        compare(page.place().block, 21);
        compare(findChild(page, "where").text, "The middle");

        keyClick(Qt.Key_S);
        const search = onPage(app, "placesPage");
        tryVerify(() => findChild(search, "words").activeFocus);
        for (const c of "whale")
            keyClick(c);
        keyClick(Qt.Key_Return);
        compare(search.rows.length, 1);
        keyClick(Qt.Key_Return);
        onPage(app, "bookPage");
        tryCompare(page, "chapter", 2);
        wait(50);
        compare(page.foundBlock, 7);
        const list = findChild(page, "text");
        verify(list.itemAtIndex(7).y >= list.contentY - 1 && list.itemAtIndex(7).y < list.contentY + list.height);
    }

    function test_bookmarks() {
        const app = makeApp();
        const page = openTale(app);
        page.go(0, {
            block: 5
        });
        wait(50);
        verify(!findChild(page, "marked").visible);
        keyClick(Qt.Key_M);
        verify(findChild(page, "marked").visible);
        compare(app.service.marks.length, 1);
        verify(/^Paragraph 4 of chapter 1/.test(app.service.marks[0].text));
        page.openList("marks");
        const places = onPage(app, "placesPage");
        compare(places.rows.length, 1);
        keyClick(Qt.Key_D);
        compare(app.service.marks, []);
    }

    function test_howItLooks() {
        const app = makeApp();
        const page = openTale(app);
        page.go(0, {
            block: 9
        });
        wait(50);
        compare(app.look.theme, "night");
        keyClick(Qt.Key_L);
        const looks = onPage(app, "looksPage");
        picture(app, "reader-looks");
        const first = looks.rows[0].value;
        keyClick(Qt.Key_Right);
        verify(looks.rows[0].value !== first);
        keyClick(Qt.Key_Left);
        compare(looks.rows[0].value, first);
        keyClick(Qt.Key_Down);
        const size = app.look.size;
        keyClick(Qt.Key_Right);
        verify(app.look.size > size);
        // Every row does something, and takes the keys on to the next.
        for (let i = 2; i < looks.rows.length - 1; i++) {
            keyClick(Qt.Key_Down);
            const before = app.kept.value;
            keyClick(Qt.Key_Right);
            verify(app.kept.value !== before, looks.rows[i].name);
        }
        picture(app, "reader-looks-end");
        app.pageStack.pop();
        onPage(app, "bookPage");
        wait(50);
        compare(page.place().block, 9);
        compare(Reading.look("junk"), Reading.look('{"size":999,"theme":"x"}'));
    }

    // H and the arrows choose, Shift takes more in, H again gives a kind.
    function test_wordsAreHighlighted() {
        const app = makeApp();
        const page = openTale(app);
        keyClick(Qt.Key_H);
        verify(page.range);
        compare(page.range.block, 0);
        keyClick(Qt.Key_Down);
        compare(page.range.block, 1);
        keyClick(Qt.Key_Left);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Right, Qt.ShiftModifier);
        keyClick(Qt.Key_Right, Qt.ShiftModifier);
        const chosen = Reading.textOf(page.range, page.blocks);
        compare(chosen, "Paragraph 0 of");
        picture(app, "reader-chosen");
        keyClick(Qt.Key_H);
        verify(page.menu.open);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(page.range, null);
        compare(app.service.notes.length, 1);
        compare(app.service.notes[0].kind, "research");
        compare(app.service.notes[0].text, chosen);
        picture(app, "reader-highlight");

        // A note over two paragraphs.
        page.choose(2, {
            from: 0,
            to: 9
        });
        page.choose(3, {
            from: 0,
            to: 9
        }, true);
        keyClick(Qt.Key_N);
        const writing = onPage(app, "notePage");
        for (const c of "why")
            keyClick(c);
        picture(app, "reader-note");
        writing.save();
        onPage(app, "bookPage");
        compare(app.service.notes.length, 2);
        compare(app.service.notes[1].note, "why");
        compare(app.service.notes[1].to_block, 3);

        keyClick(Qt.Key_A);
        const places = onPage(app, "placesPage");
        compare(places.view, "notes");
        compare(places.rows.length, 2);
        picture(app, "reader-notes");
        keyClick(Qt.Key_D);
        compare(app.service.notes.length, 1);
        app.pageStack.pop();
        onPage(app, "bookPage");
        app.pageStack.pop();
        onPage(app, "shelfPage").pick("notes");
        const all = onPage(app, "notesPage");
        tryCompare(all.rows, "length", 1);
        picture(app, "reader-all-notes");
        keyClick(Qt.Key_Return);
        const there = onPage(app, "bookPage");
        wait(50);
        compare(there.place().block, 2);
    }

    function test_linksAndNotesOfTheBook() {
        const app = makeApp();
        const page = openTale(app);
        page.go(0, {
            block: 2
        });
        wait(50);
        keyClick(Qt.Key_F);
        compare(page.menu.items.length, 2);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryVerify(() => findChild(page, "note").visible);
        picture(app, "reader-footnote");
        keyClick(Qt.Key_Escape);
        verify(!findChild(page, "note").visible);
        compare(page.chapter, 0);
        keyClick(Qt.Key_F);
        keyClick(Qt.Key_Return);
        tryCompare(page, "chapter", 1);
        wait(50);
        compare(page.place().block, 21);
        keyClick(Qt.Key_U);
        tryCompare(page, "chapter", 0);
        wait(50);
        compare(page.place().block, 2);
        compare(page.trail.length, 0);
    }

    function test_theSliderGoesFar() {
        const app = makeApp();
        const page = openTale(app);
        keyClick(Qt.Key_G);
        const slider = findChild(page, "slider");
        verify(slider.open);
        slider.went(0.75);
        tryCompare(page, "chapter", 2);
        wait(50);
        fuzzyCompare(page.progress(), 0.75, 0.03);
    }

    function test_theShelfsMenu() {
        const app = makeApp();
        const shelf = app.pageStack.currentPage;
        shelf.show("all");
        keyClick(Qt.Key_Down);
        const book = shelf.books[0];
        keyClick(Qt.Key_Menu);
        verify(shelf.menu.open);
        picture(app, "reader-book-menu");
        const act = name => shelf.bookItems(book).filter(i => i).find(i => i.name === name).act();
        act("Mark as finished");
        compare(app.service.asked, "SetRead " + book.path + " true");
        keyClick(Qt.Key_Escape);
        act("Delete it");
        verify(shelf.menu.open);
        // The first line keeps it.
        keyClick(Qt.Key_Return);
        compare(app.service.asked, "SetRead " + book.path + " true");
        act("Delete it");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(app.service.asked, "Delete " + book.path);
        act("About this book");
        onPage(app, "aboutPage");
        picture(app, "reader-about");
        app.pageStack.pop();
        onPage(app, "shelfPage");
        // Not through the setting, which has nowhere to be kept in CI.
        compare(Reading.shelf(app.books, "all", "", "author").map(b => b.author), ["Ann Author", "Herman", ""]);
    }

    function test_aComicGoesByPage() {
        const app = makeApp();
        app.service.paged = true;
        app.openBook("/b/harbour.cbz");
        const page = onPage(app, "comicPage");
        const paper = findChild(page, "paper");
        tryCompare(page, "chapter", 0);
        tryCompare(paper, "ratio", 1000 / 700);
        tryCompare(page, "target", null);
        compare(findChild(page, "where").text, "Page 1 of 3");
        // As wide as the screen: down the page first.
        keyClick(Qt.Key_Space);
        compare(page.chapter, 0);
        verify(paper.contentY > 0);
        keyClick(Qt.Key_Space);
        compare(page.chapter, 1);
        tryCompare(paper, "contentY", 0);
        keyClick(Qt.Key_I);
        compare(page.zoom, 1.5);
        const x = paper.contentX;
        keyClick(Qt.Key_Right);
        compare(page.chapter, 1);
        verify(paper.contentX > x);
        // Whole on the screen, from right to left, and that is kept.
        page.look({
            fit: "whole",
            backwards: true
        });
        tryCompare(page, "chapter", 1);
        tryVerify(() => paper.contentHeight <= paper.height + 1);
        compare(JSON.parse(app.service.view), {
            fit: "whole",
            backwards: true
        });
        keyClick(Qt.Key_Left);
        compare(page.chapter, 2);
        keyClick(Qt.Key_Right);
        compare(page.chapter, 1);
        page.look({
            fit: "strip"
        });
        const strip = findChild(page, "strip");
        tryCompare(strip, "count", 3);
        tryCompare(page, "chapter", 1);
        const y = strip.contentY;
        keyClick(Qt.Key_Space);
        verify(strip.contentY > y);
        keyClick(Qt.Key_B);
        tryCompare(page, "chapter", 2);
        keyClick(Qt.Key_M);
        compare(app.service.marks.length, 1);
        app.pageStack.pop();
        onPage(app, "shelfPage");
        app.openBook("/b/harbour.cbz");
        const again = onPage(app, "comicPage");
        compare(again.fit, "strip");
        tryCompare(again, "chapter", 2);
        keyClick(Qt.Key_A);
        compare(onPage(app, "placesPage").rows.length, 1);
        picture(app, "reader-comic-marks");
    }

    function openComic(app, fit) {
        app.service.paged = true;
        app.openBook("/b/harbour.cbz");
        const page = onPage(app, "comicPage");
        tryCompare(page, "chapter", 0);
        page.look({
            fit: fit
        });
        tryCompare(page, "chapter", 0);
        tryCompare(page, "target", null);
        wait(50);
        return page;
    }

    function drag(view, x0, y0, x1, y1) {
        const touch = touchEvent(view);
        touch.press(0, view, x0, y0).commit();
        for (let i = 1; i <= 8; i++) {
            wait(10);
            touch.move(0, view, x0 + (x1 - x0) * i / 8, y0 + (y1 - y0) * i / 8).commit();
        }
        touch.release(0, view, x1, y1).commit();
        tryVerify(() => !view.moving);
        wait(50);
    }

    // The trackpad, a finger's swipe and a tap turn a comic's pages.
    function test_swipesTurnAComicsPages() {
        const app = makeApp();
        const page = openComic(app, "whole");
        const paper = findChild(page, "paper");
        const wheel = by => {
            for (let i = 0; i < 6; i++)
                mouseWheel(paper, 300, 300, 0, by);
            wait(400);
        };
        // One page a swipe, however long it is.
        wheel(-120);
        compare(page.chapter, 1);
        wheel(-120);
        compare(page.chapter, 2);
        wheel(120);
        compare(page.chapter, 1);
        drag(paper, 300, 450, 300, 100);
        compare(page.chapter, 2);
        drag(paper, 300, 100, 300, 450);
        compare(page.chapter, 1);
        drag(paper, 500, 300, 100, 300);
        compare(page.chapter, 2);
        // Not back to the books, which a swipe to the right is elsewhere.
        drag(paper, 100, 300, 500, 300);
        compare(page.chapter, 1);
        const touch = touchEvent(paper);
        touch.press(0, paper, 690, 300).commit();
        wait(30);
        touch.release(0, paper, 690, 300).commit();
        tryCompare(page, "chapter", 2);
    }

    function test_swipesScrollAWideComicFirst() {
        const app = makeApp();
        const page = openComic(app, "width");
        const paper = findChild(page, "paper");
        mouseWheel(paper, 300, 300, 0, -240);
        tryVerify(() => paper.contentY > 0);
        compare(page.chapter, 0);
        paper.contentY = paper.lowest;
        wait(400);
        for (let i = 0; i < 6; i++)
            mouseWheel(paper, 300, 300, 0, -120);
        compare(page.chapter, 1);
        tryCompare(page, "target", null);
        compare(paper.contentY, 0);
        wait(400);
        drag(paper, 300, 450, 300, 300);
        compare(page.chapter, 1);
        verify(paper.contentY > 0);
        paper.contentY = paper.lowest;
        drag(paper, 300, 450, 300, 200);
        compare(page.chapter, 2);
    }

    function test_aComicsStripScrolls() {
        const app = makeApp();
        const page = openComic(app, "strip");
        const strip = findChild(page, "strip");
        tryCompare(strip, "count", 3);
        mouseWheel(strip, 300, 300, 0, -240);
        tryVerify(() => strip.contentY > 0);
        const y = strip.contentY;
        drag(strip, 300, 450, 300, 200);
        verify(strip.contentY > y);
    }

    function test_aWordIsLookedUp() {
        const app = makeApp();
        openTale(app);
        keyClick(Qt.Key_D);
        const page = onPage(app, "lookupPage");
        tryVerify(() => findChild(page, "word").activeFocus);
        verify(page.near.includes("Paragraph"));
        verify(!page.near.includes("for"));
        for (const c of "chapt")
            keyClick(c);
        // The one on the page before the dictionary's, and once.
        compare(page.rows.map(r => r.word), ["Chapter", "chapters"]);
        compare(page.rows[0].here, true);
        picture(app, "reader-words");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(page.entry.word, "chapter");
        compare(findChild(page, "rows").count, 2);
        picture(app, "reader-meaning");
        // Typing goes on to another.
        keyClick("Z");
        keyClick("z");
        compare(page.entry, null);
        keyClick(Qt.Key_Return);
        compare(page.entry.senses, []);
        compare(Reading.plain("a<b>&"), "a&lt;b&gt;&amp;");
    }

    function test_aBookComesFromACatalog() {
        const app = makeApp();
        const shelf = app.pageStack.currentPage;
        keyClick(Qt.Key_Menu);
        verify(shelf.menu.open);
        keyClick(Qt.Key_Return);
        const home = onPage(app, "catalogPage");
        compare(home.rows.map(r => r.title), ["Project Gutenberg", "Standard Ebooks", "ManyBooks", "Wikisource"]);
        // One of the owner's own.
        keyClick(Qt.Key_N);
        const address = findChild(home, "address");
        address.text = "broken.example";
        keyClick(Qt.Key_Return);
        compare(app.service.asked, "Catalog https://broken.example");
        compare(home.problem, "this is not a catalog");
        address.text = "pier.example";
        keyClick(Qt.Key_Return);
        compare(app.catalogs, [
            {
                title: "Pier Library",
                url: "https://pier.example"
            }
        ]);
        compare(home.problem, "");
        picture(app, "reader-catalogs");
        tryCompare(findChild(home, "entries"), "currentIndex", 4);
        keyClick(Qt.Key_Return);
        const pier = nextPage(app, home);
        compare(pier.rows.length, 3);
        picture(app, "reader-catalog");
        pier.open(pier.rows[2]);
        compare(app.service.asked, "Catalog https://pier.example/?page=2");
        compare(pier.rows.length, 4);
        for (const c of "keep")
            keyClick(c);
        keyClick(Qt.Key_Return);
        const found = nextPage(app, pier);
        compare(app.service.asked, "SearchCatalog https://pier.example/search.xml keep");
        found.open(found.rows[1]);
        const offer = onPage(app, "offerPage");
        picture(app, "reader-offer");
        keyClick(Qt.Key_Return);
        compare(app.service.asked, "https://pier.example/1.epub The Keeper epub");
        compare(offer.got, 50);
        tryVerify(() => offer.ready);
        keyClick(Qt.Key_Return);
        compare(onPage(app, "bookPage").path, "/home/user/Books/The Keeper.epub");
        // The catalog knows it now, and opens it.
        app.pageStack.pop(found);
        tryCompare(found, "status", PageStatus.Active);
        app.books = app.books.concat([
            {
                path: "/home/user/Books/The Keeper.epub",
                title: "The Keeper",
                author: "",
                fault: "",
                progress: 0,
                opened: 0
            }
        ]);
        const list = findChild(found, "entries");
        compare(list.itemAtIndex(1).mark, "books");
        compare(list.itemAtIndex(0).mark, "");
        picture(app, "reader-catalog-owned");
        found.open(found.rows[1]);
        compare(onPage(app, "bookPage").path, "/home/user/Books/The Keeper.epub");
    }

    function test_gutenberg() {
        const app = makeApp();
        app.pageStack.currentPage.pick("catalogs");
        const home = onPage(app, "catalogPage");
        keyClick(Qt.Key_Return);
        const first = nextPage(app, home);
        for (const c of "whale")
            keyClick(c);
        keyClick(Qt.Key_Return);
        const found = nextPage(app, first);
        compare(app.service.asked, "SearchCatalog " + Reading.GUTENBERG.search + " whale");
        // Its books are pages of their own, passed over.
        found.open({
            title: "The Whale",
            page: "https://pier.example/2701.opds",
            files: []
        });
        compare(onPage(app, "offerPage").book.author, "Herman");
        compare(app.pageStack.depth, 5);
    }

    function test_wikisourceHasItsLanguages() {
        const app = makeApp();
        app.pageStack.currentPage.pick("catalogs");
        const home = onPage(app, "catalogPage");
        home.open(home.rows[3]);
        const languages = nextPage(app, home);
        verify(languages.rows.length >= 12);
        picture(app, "reader-wikisource");
        keyClick(Qt.Key_Return);
        nextPage(app, languages);
        verify(/^Catalog https:\/\/[a-z]+\.wikisource\.org/.test(app.service.asked), app.service.asked);
    }

    function test_ownCatalogsCanGo() {
        const app = makeApp();
        app.catalogStore.value = '[{"title":"Mine","url":"https://mine.example"}]';
        app.pageStack.currentPage.pick("catalogs");
        const home = onPage(app, "catalogPage");
        keyClick(Qt.Key_D);
        compare(home.rows.length, 5);
        for (let i = 0; i < 4; i++)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_D);
        compare(home.rows.length, 4);
        compare(Reading.catalogs("junk"), []);
    }

    function test_anotherAppOpensABook() {
        const app = makeApp();
        app.openRoute("/book", '{"path":"/b/whale.epub"}');
        const page = onPage(app, "bookPage");
        compare(page.path, "/b/whale.epub");
        app.openRoute("/book", '{"path":"/b/tale.epub"}');
        compare(onPage(app, "bookPage").path, "/b/tale.epub");
        compare(app.pageStack.depth, 2);
    }

    // Draws pages of real books for a look at them; checks nothing without.
    function test_pictures() {
        if (!real)
            return;
        const app = makeApp(realApp);
        const shelf = app.pageStack.currentPage;
        shelf.show("all");
        keyClick(Qt.Key_Down);
        shot(app, "reader-shelf");
        app.books.forEach((book, n) => {
            app.setLook("theme", ["night", "sepia", "day"][n % 3]);
            shelf.open(book);
            const page = onPage(app, "bookPage");
            page.go(3);
            tryCompare(page, "chapter", 3);
            shot(app, "reader-book" + n);
            keyClick(Qt.Key_Space);
            app.setLook("hyphens", true);
            app.setLook("align", "justify");
            shot(app, "reader-book" + n + "-even");
            app.setLook("hyphens", false);
            app.setLook("align", "left");
            keyClick(Qt.Key_H);
            keyClick(Qt.Key_Right);
            keyClick(Qt.Key_Right, Qt.ShiftModifier);
            shot(app, "reader-book" + n + "-words");
            keyClick(Qt.Key_Escape);
            keyClick(Qt.Key_C);
            onPage(app, "placesPage");
            shot(app, "reader-book" + n + "-contents");
            app.pageStack.pop();
            onPage(app, "bookPage");
            app.pageStack.pop();
            onPage(app, "shelfPage");
        });
    }
}
