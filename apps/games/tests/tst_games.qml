import QtQuick
import QtTest
import Sailfish.Silica 1.0
import ".."

// The pages around the games at the Zinwa Q25's app size.
TestCase {
    id: suite

    name: "Games"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // Steps nothing in the app took: with those the trackpad leaves it.
    property int strays: 0

    Keys.onPressed: event => {
        if (event.key >= Qt.Key_Left && event.key <= Qt.Key_Down)
            ++strays;
    }

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    Component {
        id: gamesApp

        GamesApp {
            width: 720
            height: 604
        }
    }

    function makeApp() {
        const app = createTemporaryObject(gamesApp, suite);
        app.recent = [];
        tryCompare(app.pageStack, "busy", false);
        onPage(app, "gamesPage");
        return app;
    }

    function onPage(app, name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && app.pageStack.currentPage.status === PageStatus.Active);
        tryCompare(app.pageStack, "busy", false);
        return app.pageStack.currentPage;
    }

    function picture(item, name) {
        if (shots === "")
            return;
        wait(300);
        const image = grabImage(item);
        image.save(shots + "/" + name + ".png");
    }

    function openGame(app, id) {
        app.open(id);
        return onPage(app, "playPage");
    }

    function test_theGamesAreListed() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const grid = findChild(page, "gamesGrid");
        compare(grid.count, app.catalog.length);
        verify(grid.activeFocus);
        picture(app, "games-list");
        keyClick(Qt.Key_Right);
        compare(grid.currentIndex, 1);
        // A letter goes to a game by its name.
        const last = page.games[page.games.length - 1].title[0];
        keyClick(last);
        compare(page.games[grid.currentIndex].title[0], last);
        // Tab goes to the next kind.
        keyClick(Qt.Key_Tab);
        compare(page.group, "Arcade");
        verify(page.games.length > 0 && page.games.every(g => g.group === "Arcade"));
        compare(grid.currentIndex, 0);
        picture(app, "games-arcade");
        keyClick(Qt.Key_Backtab);
        compare(page.group, "");
    }

    Component {
        id: frame

        Loader {
            width: 340
            height: 280
        }
    }

    function test_theFrameShowsTheLastGame() {
        const app = makeApp();
        const card = createTemporaryObject(frame, suite, {
            sourceComponent: app.cover
        });
        verify(!findChild(card, "coverName").visible);
        const game = app.catalog[3];
        openGame(app, game.id);
        tryCompare(findChild(card, "coverName"), "text", game.title);
        verify(findChild(card, "coverName").visible);
        compare(findChild(card, "coverPicture").game, game.id);
        picture(card, "games-frame");
    }

    function test_aGameIsPlayedAndLeft() {
        const app = makeApp();
        keyClick(Qt.Key_S);
        keyClick(Qt.Key_Return);
        const page = onPage(app, "playPage");
        compare(page.shown, "title");
        const menu = findChild(page, "gameMenu");
        verify(menu.activeFocus);
        picture(app, "games-title");
        keyClick(Qt.Key_Return);
        compare(page.shown, "play");
        verify(page.running);
        const view = findChild(page, "gameView");
        verify(view.activeFocus);
        verify(view.playing);
        view.pauseAsked();
        compare(page.shown, "pause");
        verify(!view.playing);
        compare(menu.items[0][0], "Resume");
        // The last line is reached by the keys, and is on the screen.
        const row = findChild(menu, "menuRow" + (menu.items.length - 1));
        for (let i = 0; i < menu.items.length; ++i)
            keyClick(Qt.Key_Down);
        verify(row.lit);
        tryVerify(() => row.y > 0 && row.mapToItem(menu, 0, row.height).y <= menu.height);
        picture(app, "games-paused-end");
        picture(app, "games-paused");
        keyClick(Qt.Key_P);
        compare(page.shown, "play");
        keyClick(Qt.Key_Escape);
        compare(page.shown, "title");
        compare(menu.items[0][0], "Continue");
        compare(menu.items[1][0], "New game");
        keyClick(Qt.Key_Escape);
        onPage(app, "gamesPage");
        compare(app.recent, [page.game.id]);
        // The game is as it was left.
        app.open(page.game.id);
        compare(onPage(app, "playPage"), page);
        verify(page.begun);
    }

    function test_theTrackpadStaysInAGame() {
        const app = makeApp();
        const arrows = [Qt.Key_Left, Qt.Key_Up, Qt.Key_Right, Qt.Key_Down];
        strays = 0;
        for (const id of ["snake", "sudoku"]) {
            const page = openGame(app, id);
            arrows.forEach(key => keyClick(key));
            page.play();
            verify(findChild(page, "gameView").playing);
            arrows.forEach(key => keyClick(key));
            findChild(page, "gameView").pauseAsked();
            arrows.forEach(key => keyClick(key));
            app.pageStack.pop(null, PageStackAction.Immediate);
            onPage(app, "gamesPage");
        }
        compare(strays, 0);
    }

    function test_theRulesAreRead() {
        const app = makeApp();
        const page = openGame(app, "snake");
        page.explain();
        const how = findChild(page, "howToPlay");
        verify(how.activeFocus);
        verify(findChild(how, "howTitle").text !== "");
        picture(app, "games-how");
        for (let i = 0; i < how.count + 2; ++i)
            keyClick(Qt.Key_Right);
        verify(how.onKeys);
        compare(findChild(how, "howTitle").text, "The keys");
        picture(app, "games-keys");
        keyClick(Qt.Key_Return);
        compare(page.shown, "title");
    }

    function test_theChoiceIsKept() {
        const app = makeApp();
        const page = openGame(app, "sudoku");
        const menu = findChild(page, "gameMenu");
        const view = findChild(page, "gameView");
        const was = view.option;
        const row = menu.items.findIndex(i => i.length > 2);
        verify(row > 0);
        for (let i = 0; i < row; ++i)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Right);
        const values = page.game.choice.values;
        compare(view.option, (was + 1) % values.length);
        compare(menu.items[row][2], values[view.option]);
        keyClick(Qt.Key_Left);
        compare(view.option, was);
    }

    function test_onlyOneGameIsKept() {
        const app = makeApp();
        openGame(app, "snake");
        app.pageStack.pop();
        onPage(app, "gamesPage");
        const page = openGame(app, "sudoku");
        compare(app.playing, page);
        compare(app.recent, ["sudoku", "snake"]);
        // Those played last come first.
        app.pageStack.pop();
        const list = onPage(app, "gamesPage");
        compare(list.games.slice(0, 2).map(g => g.id), ["sudoku", "snake"]);
    }

    function test_aTiltGameAsksForTheSensor() {
        const app = makeApp();
        const tilt = app.catalog.find(g => g.group === "Tilt");
        if (!tilt)
            return;
        const page = openGame(app, tilt.id);
        verify(!app.tilting);
        page.play();
        verify(page.wantsTilt);
    }
}
