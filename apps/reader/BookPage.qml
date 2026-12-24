pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// A book, a chapter at a time. Space or a tap at the right turns the page,
// N and P go by chapter, Menu has the rest.
SablePage {
    id: page

    property var app
    property string path
    property var book: null
    property int chapter: -1
    property var blocks: []
    property var marks: []
    property string problem
    // The block a search or the contents led to.
    property int foundBlock: -1
    // Where to be once the chapter is there: { block, part }, { id } or { end }.
    property var target: null
    property var lastPlace: ({})
    // The swipe under way: how far it went, and where in the chapter it began.
    property var swipe: null
    readonly property var colors: Reading.themes[app.look.theme]
    readonly property bool paged: book !== null && book.paged === true
    // A picture page: 1 as wide as the screen, 0 whole on it, more for a part.
    property real zoom: 1
    property real pan: 0 // how far to the right of it, 0 to 1

    objectName: "bookPage"
    Component.onCompleted: app.service.ask("Open", "s", [path], json => {
        const opened = JSON.parse(json);
        page.book = opened;
        page.marks = opened.marks;
        app.reading = opened.title;
        page.go(Math.min(opened.place.chapter, opened.sizes.length - 1), opened.place);
    }, error => page.problem = qsTr("This book could not be opened."))
    Component.onDestruction: if (app)
        app.reading = ""
    onStatusChanged: {
        if (status === PageStatus.Active) {
            page.forceActiveFocus();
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
        app.service.ask("Chapter", ["s", "u"], [path, n], json => {
            page.target = where || {};
            page.chapter = n;
            page.blocks = JSON.parse(json);
            page.problem = "";
            // The next page is drawn meanwhile.
            if (page.paged && n + 1 < page.book.sizes.length)
                app.service.ask("Chapter", ["s", "u"], [path, n + 1]);
            Qt.callLater(page.settle);
        }, () => page.problem = qsTr("This chapter could not be read."));
        return true;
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
        if (where.end)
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
        if (paged || !item || !(item.lineStep > 0))
            return y;
        const line = Math.floor((y - item.y - item.firstLine) / item.lineStep);
        return line < 0 || line >= item.lines ? y : item.y + item.firstLine + line * item.lineStep;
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
        return moveTo(back < list.contentY - list.height && item ? back + item.lineStep : back);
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
    }

    function restyle(key, value) {
        const at = place();
        app.setLook(key, value);
        target = at;
        Qt.callLater(settle);
    }

    function magnify(by) {
        zoom = Reading.step([0, 1, 1.5, 2, 3], zoom, by);
        if (zoom <= 1)
            pan = 0;
    }

    // Sideways on a page wider than the screen; elsewhere another page.
    function side(by) {
        if (zoom <= 1 || (by > 0 ? pan >= 1 : pan <= 0))
            return turn(by);
        pan = Math.max(0, Math.min(1, pan + by * 0.34));
        return true;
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
    function lookUp() {
        const last = list.indexAt(1, list.contentY + list.height - 2);
        pageStack.push(Qt.resolvedUrl("LookupPage.qml"), {
            app: app,
            near: paged ? [] : Reading.wordsOf(blocks.slice(place().block, last < 0 ? undefined : last + 1))
        });
    }

    function styles() {
        const look = app.look;
        menu.show(qsTr("How it looks"), [
            {
                icon: "text-size",
                name: qsTr("Larger text (I)"),
                act: () => restyle("size", Reading.step(Reading.sizes, look.size, 1))
            },
            {
                icon: "text-size",
                name: qsTr("Smaller text (O)"),
                act: () => restyle("size", Reading.step(Reading.sizes, look.size, -1))
            },
            {
                icon: "palette",
                name: qsTr("Paper: %1").arg(Reading.themes[look.theme].name),
                act: () => again("theme", Reading.after(Reading.themeOrder, look.theme))
            },
            {
                icon: "letters",
                name: look.font === "serif" ? qsTr("Letters: with serifs") : qsTr("Letters: plain"),
                act: () => again("font", Reading.after(Reading.fonts, look.font))
            },
            {
                icon: "lines",
                name: qsTr("Lines: %1").arg(Reading.spacingNames[Reading.spacings.indexOf(look.spacing)]),
                act: () => again("spacing", Reading.after(Reading.spacings, look.spacing))
            },
            {
                icon: look.justify ? "ticked" : "unticked",
                name: qsTr("Even right edge"),
                act: () => again("justify", !look.justify)
            }
        ]);
    }

    // A choice of several: the menu stays, on the same line, to go on.
    function again(key, value) {
        restyle(key, value);
        styles();
        menu.current = menu.last;
    }

    function openMenu() {
        menu.show(book ? book.title : "", [paged ? null : {
                icon: "contents",
                name: qsTr("Contents (C)"),
                act: () => openList("contents")
            },
            {
                icon: "bookmark",
                name: markHere >= 0 ? qsTr("Take the bookmark off (M)") : qsTr("Bookmark this page (M)"),
                act: mark
            },
            {
                icon: "place",
                name: qsTr("Bookmarks"),
                act: () => openList("marks")
            },
            paged ? null : {
                icon: "search",
                name: qsTr("Search in the book (S)"),
                act: () => openList("search")
            },
            {
                icon: "dictionary",
                name: qsTr("Look up a word (D)"),
                act: lookUp
            },
            paged ? {
                icon: "switch",
                name: zoom === 0 ? qsTr("As wide as the screen") : qsTr("The whole page"),
                act: () => zoom = zoom === 0 ? 1 : 0
            } : null, paged ? {
                icon: "search",
                name: qsTr("Larger (I)"),
                act: () => magnify(1)
            } : {
                icon: "text-size",
                name: qsTr("How it looks (L)"),
                act: styles
            },
            {
                icon: "next",
                name: paged ? qsTr("Next page (N)") : qsTr("Next chapter (N)"),
                act: () => go(chapter + 1)
            },
            {
                icon: "books",
                name: qsTr("All books"),
                act: () => pageStack.pop()
            }
        ]);
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Space:
            turn(event.modifiers & Qt.ShiftModifier ? -1 : 1);
            return true;
        case Qt.Key_Right:
            side(1);
            return true;
        case Qt.Key_Left:
            side(-1);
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
            lookUp();
            return true;
        case Qt.Key_M:
            mark();
            return true;
        case Qt.Key_I:
        case Qt.Key_O:
            if (paged)
                magnify(event.key === Qt.Key_I ? 1 : -1);
            else
                restyle("size", Reading.step(Reading.sizes, app.look.size, event.key === Qt.Key_I ? 1 : -1));
            return true;
        case Qt.Key_C:
        case Qt.Key_S:
            if (!paged)
                openList(event.key === Qt.Key_C ? "contents" : "search");
            return true;
        case Qt.Key_L:
            if (!paged)
                styles();
            return true;
        }
        return false;
    }

    Rectangle {
        anchors.fill: parent
        color: page.paged ? Look.black : page.colors.paper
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
            height: page.paged ? 0 : 14 * page.u
        }
        delegate: page.paged ? picturePage : words
        onMovementEnded: later.restart()
        onContentYChanged: {
            page.lastPlace = page.place();
            later.restart();
        }

        Component {
            id: words

            BlockView {
                required property var modelData
                required property int index

                width: list.width
                u: page.u
                block: modelData
                look: page.app.look
                colors: page.colors
                found: index === page.foundBlock
                tall: list.height - 40 * page.u
            }
        }
        Component {
            id: picturePage

            Image {
                required property var modelData
                readonly property real ratio: modelData.width > 0 ? modelData.height / modelData.width : 1.5
                readonly property real fit: page.zoom > 0 ? list.width * page.zoom : Math.min(list.width, list.height / ratio)

                objectName: "picturePage"
                x: fit > list.width ? (list.width - fit) * page.pan : (list.width - fit) / 2
                width: fit
                height: fit * ratio
                fillMode: Image.PreserveAspectFit
                source: modelData.image ? "file://" + modelData.image : ""
                sourceSize.width: Math.ceil(fit)
                asynchronous: true
            }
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
            onPointChanged: if (active)
                y1 = point.scenePosition.y
            onActiveChanged: {
                if (active) {
                    y0 = y1 = point.scenePosition.y;
                    return page.pull(true, 0);
                }
                page.pull(false, y0 - y1);
                page.letGo();
            }
        }
        TapHandler {
            // The left third back, the rest on; held, the menu.
            onTapped: point => page.turn(list.mapFromGlobal(point.globalPosition).x < list.width / 3 ? -1 : 1)
            onLongPressed: page.openMenu()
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
        visible: !page.paged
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
            color: page.paged ? Look.line : page.colors.line
        }
        Text {
            objectName: "where"
            x: 20 * page.u
            width: parent.width - far.width - 3 * x
            anchors.verticalCenter: parent.verticalCenter
            text: {
                if (!page.book || page.chapter < 0)
                    return "";
                if (page.paged)
                    return qsTr("Page %1 of %2").arg(page.chapter + 1).arg(page.book.sizes.length);
                const at = Reading.heading(page.book.contents, page.chapter);
                return at >= 0 ? page.book.contents[at].title : page.book.title;
            }
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: page.paged ? Look.muted : page.colors.soft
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
                color: page.paged ? Look.muted : page.colors.soft
                font.family: Theme.fontFamily
                font.pixelSize: 12 * page.u
            }
        }
    }
}
