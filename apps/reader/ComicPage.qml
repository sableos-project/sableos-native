pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// A comic or a PDF: a page at a time, whole or as wide as the screen, or all
// of them in one long strip. Space or a tap at the right goes on, at the left
// back, the other way round for one that is read from right to left. How it
// is looked at is kept with it.
SablePage {
    id: page

    property var app
    property string path
    property var book: null
    property int chapter: -1 // the page
    property var marks: []
    property var start: null
    property string problem
    property string fit: "width" // "whole", "width" or "strip"
    property bool backwards: false
    property real zoom: 1
    property var sizes: ({}) // of the pages seen: { n: [width, height] }
    // The swipe under way: how far it went, and where on the page it began.
    property var swipe: null
    property var target: null // where to be on it: { part } or { end }
    readonly property bool strip: fit === "strip"
    readonly property int count: book ? book.sizes.length : 0
    readonly property var fits: [
        {
            id: "whole",
            name: qsTr("Whole page"),
            icon: "frame"
        },
        {
            id: "width",
            name: qsTr("As wide as the screen"),
            icon: "switch"
        },
        {
            id: "strip",
            name: qsTr("One long strip"),
            icon: "lines"
        }
    ]
    readonly property int markHere: marks.findIndex(m => m.chapter === chapter)

    objectName: "comicPage"
    // A swipe to the right is a page's turn; at the first one it leaves.
    backNavigation: strip || chapter <= 0 && !backwards
    Component.onCompleted: app.service.ask("Open", "s", [path], json => {
        const opened = JSON.parse(json);
        try {
            const view = JSON.parse(opened.view || "{}");
            page.fit = page.fits.some(f => f.id === view.fit) ? view.fit : "width";
            page.backwards = view.backwards === true;
        } catch (e) {}
        page.book = opened;
        page.marks = opened.marks;
        app.reading = opened.title;
        const place = page.start || opened.place;
        page.go(Math.min(place.chapter, opened.sizes.length - 1), place);
    }, () => page.problem = qsTr("This book could not be opened."))
    Component.onDestruction: if (app)
        app.reading = ""
    onStatusChanged: {
        if (status === PageStatus.Active)
            page.forceActiveFocus();
        else if (status === PageStatus.Deactivating)
            keep();
    }

    // The picture of a page, for `done`: { image, width, height }.
    function picture(n, done) {
        app.service.ask("Chapter", ["s", "u", "b"], [path, n, false], json => {
            const block = JSON.parse(json)[0] || {};
            if (block.width > 0 && !sizes[n]) {
                sizes[n] = [block.width, block.height];
                sizesChanged();
            }
            done(block);
        }, () => done({
                image: ""
            }));
    }
    function ratio(n) {
        const size = sizes[n] || sizes[chapter];
        return size ? size[1] / size[0] : 1.5;
    }

    function go(n, where) {
        if (n < 0 || n >= count)
            return false;
        const same = n === chapter;
        chapter = n;
        if (strip) {
            list.positionViewAtIndex(n, ListView.Beginning);
            list.forceLayout();
            const item = list.itemAtIndex(n);
            if (item && where && where.part)
                list.contentY = Math.min(item.y + item.height * where.part, list.lowest);
            later.restart();
            return true;
        }
        target = where || {};
        if (same && single.ready)
            settle();
        else
            single.load(n);
        later.restart();
        return true;
    }

    function settle() {
        if (!target)
            return;
        const at = target.end ? 1 : 0;
        paper.contentY = target.end ? paper.lowest : Math.min(paper.lowest, (target.part || 0) * paper.contentHeight);
        // Read from right to left it begins at its right.
        paper.contentX = Math.max(0, paper.contentWidth - paper.width) * (backwards ? 1 - at : at);
        target = null;
    }

    // One screen on or back.
    function turn(by) {
        const view = strip ? list : paper;
        const lowest = strip ? list.lowest : paper.lowest;
        const y = view.contentY;
        if (by > 0 ? y >= lowest - 2 : y <= view.originY + 2)
            return strip ? true : go(chapter + by, by > 0 ? {} : {
                end: true
            });
        // Some of what was read stays, to go on from.
        view.contentY = Math.max(view.originY, Math.min(lowest, y + by * view.height * 0.88));
        return true;
    }

    function scroll(by) {
        const view = strip ? list : paper;
        const lowest = strip ? list.lowest : paper.lowest;
        if (by > 0 ? view.contentY >= lowest - 2 : view.contentY <= view.originY + 2)
            return turn(by);
        view.contentY = Math.max(view.originY, Math.min(lowest, view.contentY + by * 60 * u));
        return true;
    }

    // A swipe that starts at the page's end and goes on is to the next page,
    // and one over its start to the one before; so is one to the side, where
    // there is nothing at the side to see. One page a swipe.
    function pull(starts, dx, dy) {
        if (strip)
            return;
        if (starts)
            swipe = {
                x: 0,
                y: 0,
                low: paper.contentY >= paper.lowest - 2,
                high: paper.contentY <= 2,
                wide: paper.contentWidth > paper.width + 1
            };
        if (!swipe)
            return;
        swipe.x += dx;
        swipe.y += dy;
        const far = 60 * u;
        const x = Math.abs(swipe.x), y = Math.abs(swipe.y);
        const sideways = x > far && x > 2 * y && !swipe.wide;
        let by = 0;
        if (sideways)
            by = swipe.x > 0 !== backwards ? 1 : -1;
        else if (y > far && y > x)
            by = swipe.y > 0 ? (swipe.low ? 1 : 0) : (swipe.high ? -1 : 0);
        if (by === 0)
            return;
        swipe = null;
        // What is left of the swipe does not run on into the new page.
        paper.interactive = false;
        go(chapter + by, by > 0 ? {} : {
            end: true
        });
    }
    function letGo() {
        swipe = null;
        paper.interactive = true;
    }

    // Sideways on a page wider than the screen, elsewhere another one.
    function side(by) {
        const far = paper.contentWidth - paper.width;
        const to = Math.max(0, Math.min(far, paper.contentX + by * paper.width * 0.4));
        if (!strip && far > 1 && Math.abs(to - paper.contentX) > 1) {
            paper.contentX = to;
            return true;
        }
        const on = backwards ? -by : by;
        return strip ? turn(on) : go(chapter + on, on > 0 ? {} : {
            end: true
        });
    }

    function place() {
        const y = strip ? list.contentY + 2 : paper.contentY;
        if (!strip)
            return {
                chapter: Math.max(0, chapter),
                block: 0,
                part: paper.contentHeight > 0 ? Math.max(0, Math.min(0.999, y / paper.contentHeight)) : 0
            };
        const n = Math.max(0, list.indexAt(1, y));
        const item = list.itemAtIndex(n);
        return {
            chapter: n,
            block: 0,
            part: item && item.height > 0 ? Math.max(0, Math.min(0.999, (y - item.y) / item.height)) : 0
        };
    }

    function progress() {
        if (count === 0)
            return 0;
        if (chapter === count - 1 && (strip ? list.contentY >= list.lowest - 2 : true))
            return 1;
        return (Math.max(0, chapter) + (strip ? place().part : 0)) / count;
    }

    function keep() {
        if (book && chapter >= 0)
            app.service.ask("SetPlace", ["s", "s", "d"], [path, JSON.stringify(place()), progress()]);
    }

    function look(change) {
        const at = place();
        for (const key in change)
            page[key] = change[key];
        zoom = 1;
        app.service.ask("SetView", ["s", "s"], [path, JSON.stringify({
                fit: fit,
                backwards: backwards
            })]);
        chapter = -1;
        Qt.callLater(() => go(at.chapter, at));
    }

    // Larger or smaller around the middle of the screen, or around `at`.
    function magnify(to, at) {
        const old = zoom;
        zoom = Math.max(1, Math.min(6, to));
        const view = strip ? list : paper;
        const by = zoom / old;
        const x = at ? at.x : view.width / 2;
        const y = at ? at.y : view.height / 2;
        if (strip)
            return;
        paper.contentX = Math.max(0, Math.min(Math.max(0, paper.contentWidth - paper.width), (paper.contentX + x) * by - x));
        paper.contentY = Math.max(0, Math.min(paper.lowest, (paper.contentY + y) * by - y));
    }

    function mark() {
        const at = place();
        setMarks(markHere >= 0 ? marks.filter((m, i) => i !== markHere) : marks.concat([at]).sort((a, b) => a.chapter - b.chapter));
    }
    function setMarks(next) {
        marks = next;
        app.service.ask("SetMarks", ["s", "s"], [path, JSON.stringify(next)]);
    }

    function openMarks() {
        pageStack.push(Qt.resolvedUrl("PlacesPage.qml"), {
            reader: page,
            view: "marks"
        });
    }

    function tapped(x) {
        if (x < width * 0.3)
            side(-1);
        else if (x > width * 0.7)
            side(1);
        else
            slider.show();
    }

    function openMenu() {
        menu.show(book ? book.title : "", fits.map(f => ({
                    icon: f.id === fit ? "check" : f.icon,
                    name: f.name,
                    act: () => look({
                            fit: f.id
                        })
                })).concat([
            {
                icon: backwards ? "ticked" : "unticked",
                name: qsTr("Read from right to left"),
                key: "R",
                act: () => look({
                        backwards: !backwards
                    })
            },
            strip ? null : {
                icon: "search",
                name: qsTr("Larger"),
                key: "I",
                act: () => magnify(zoom * 1.5)
            },
            {
                icon: "percent",
                name: qsTr("Go to another page"),
                key: "G",
                act: () => slider.show()
            },
            {
                icon: "bookmark",
                name: markHere >= 0 ? qsTr("Take the bookmark off") : qsTr("Bookmark this page"),
                key: "M",
                act: mark
            },
            {
                icon: "place",
                name: qsTr("Bookmarks"),
                key: "A",
                act: openMarks
            },
            {
                icon: "books",
                name: qsTr("All books"),
                act: () => pageStack.pop()
            }
        ]));
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Space:
            return turn(event.modifiers & Qt.ShiftModifier ? -1 : 1);
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_PageDown:
            turn(1);
            return true;
        case Qt.Key_PageUp:
            turn(-1);
            return true;
        case Qt.Key_Right:
            side(1);
            return true;
        case Qt.Key_Left:
            side(-1);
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
            go(0);
            return true;
        case Qt.Key_B:
            go(count - 1);
            return true;
        case Qt.Key_M:
            mark();
            return true;
        case Qt.Key_A:
            openMarks();
            return true;
        case Qt.Key_G:
            slider.show();
            return true;
        case Qt.Key_R:
            look({
                backwards: !backwards
            });
            return true;
        case Qt.Key_L:
            look({
                fit: Reading.after(fits.map(f => f.id), fit)
            });
            return true;
        case Qt.Key_I:
        case Qt.Key_O:
            if (!strip)
                magnify(event.key === Qt.Key_I ? zoom * 1.5 : zoom / 1.5);
            return true;
        }
        return false;
    }

    // What fingers and the trackpad do beyond scrolling. It lies on what
    // scrolls, inside the view: the view keeps a press or a swipe from
    // anything behind it.
    component Hands: Item {
        WheelHandler {
            target: null
            acceptedDevices: PointerDevice.AllDevices
            blocking: false
            // The trackpad's swipes have a beginning and an end; a mouse
            // wheel's have not, and end with a pause.
            onWheel: event => {
                const phased = event.phase !== Qt.NoScrollPhase;
                if (event.phase === Qt.ScrollEnd) {
                    pause.stop();
                    return page.letGo();
                }
                page.pull(phased ? event.phase === Qt.ScrollBegin : !pause.running, -(event.pixelDelta.x || event.angleDelta.x / 2), -(event.pixelDelta.y || event.angleDelta.y / 2));
                pause.restart();
            }
        }
        Timer {
            id: pause

            interval: 300
            onTriggered: page.letGo()
        }
        PointHandler {
            property point from
            property point to

            acceptedDevices: PointerDevice.TouchScreen
            onPointChanged: if (active)
                to = point.scenePosition
            onActiveChanged: {
                if (active) {
                    from = to = point.scenePosition;
                    return page.pull(true, 0, 0);
                }
                if (!pinch.active)
                    page.pull(false, from.x - to.x, from.y - to.y);
                page.letGo();
            }
        }
        PinchHandler {
            id: pinch

            property real before: 1

            target: null
            enabled: !page.strip
            onActiveChanged: {
                before = page.zoom;
                page.swipe = null;
            }
            onActiveScaleChanged: if (active)
                page.magnify(before * activeScale, paper.mapFromItem(null, centroid.scenePosition))
        }
        TapHandler {
            onTapped: point => page.tapped(page.mapFromGlobal(point.globalPosition).x)
            onDoubleTapped: {
                if (!page.strip && page.zoom > 1)
                    page.magnify(1);
            }
            onLongPressed: page.openMenu()
        }
    }

    Flickable {
        id: paper

        readonly property real lowest: Math.max(0, contentHeight - height)
        readonly property real ratio: page.ratio(page.chapter)
        readonly property real fitted: page.fit === "whole" ? Math.min(width, height / ratio) : width
        readonly property bool open: !page.strip

        objectName: "paper"
        anchors {
            top: parent.top
            bottom: foot.top
        }
        width: parent.width
        visible: open
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: fitted * page.zoom
        contentHeight: fitted * ratio * page.zoom
        onContentYChanged: later.restart()
        onMovementEnded: later.restart()

        Image {
            id: single

            property bool ready: false

            function load(n) {
                ready = false;
                page.picture(n, block => {
                    if (page.chapter !== n)
                        return;
                    source = block.image ? "file://" + block.image : "";
                    ready = true;
                    Qt.callLater(page.settle);
                    // The next one is drawn meanwhile.
                    if (n + 1 < page.count)
                        page.picture(n + 1, () => {});
                });
            }

            objectName: "picturePage"
            x: Math.max(0, (paper.width - width) / 2)
            y: Math.max(0, (paper.height - height) / 2)
            width: paper.contentWidth
            height: paper.contentHeight
            fillMode: Image.PreserveAspectFit
            // Sharp when it is made larger, up to what memory allows.
            sourceSize.width: Math.ceil(paper.fitted * Math.min(3, Math.ceil(page.zoom)))
            asynchronous: true
            mipmap: true
        }
        Hands {
            width: Math.max(paper.width, paper.contentWidth)
            height: Math.max(paper.height, paper.contentHeight)
        }
    }
    ListView {
        id: list

        readonly property real lowest: Math.max(originY, originY + contentHeight - height)

        objectName: "strip"
        anchors.fill: paper
        visible: page.strip
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        cacheBuffer: 2 * height
        keyNavigationEnabled: false
        model: page.strip ? page.count : 0
        onContentYChanged: {
            const n = indexAt(1, contentY + height / 2);
            if (n >= 0 && page.strip)
                page.chapter = n;
            later.restart();
        }
        delegate: Image {
            required property int index

            objectName: "stripPage"
            width: list.width
            height: Math.round(width * page.ratio(index))
            fillMode: Image.PreserveAspectFit
            sourceSize.width: Math.ceil(width)
            asynchronous: true
            Component.onCompleted: page.picture(index, block => source = block.image ? "file://" + block.image : "")
        }

        Hands {
            y: list.originY
            z: 1
            width: list.width
            height: Math.max(list.height, list.contentHeight)
        }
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
            color: Look.line
        }
        Text {
            objectName: "where"
            x: 20 * page.u
            anchors.verticalCenter: parent.verticalCenter
            text: page.chapter >= 0 ? qsTr("Page %1 of %2").arg(page.chapter + 1).arg(page.count) : ""
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 12 * page.u
        }
        SableIcon {
            objectName: "marked"
            anchors {
                right: parent.right
                rightMargin: 20 * page.u
                verticalCenter: parent.verticalCenter
            }
            visible: page.markHere >= 0
            name: "bookmark"
            size: 15 * page.u
            color: Look.accent
        }
    }
    PartBar {
        id: slider

        objectName: "slider"
        u: page.u
        at: page.count > 1 ? Math.max(0, page.chapter) / (page.count - 1) : 0
        step: 1 / Math.max(1, page.count - 1)
        backwards: page.backwards
        told: part => qsTr("Page %1 of %2").arg(Math.round(part * Math.max(0, page.count - 1)) + 1).arg(page.count)
        actions: [
            {
                id: "marks",
                icon: "bookmark",
                name: page.markHere >= 0 ? qsTr("Marked") : qsTr("Bookmark"),
                on: page.markHere >= 0
            },
            {
                id: "fit",
                icon: page.fits.find(f => f.id === page.fit).icon,
                name: page.strip ? qsTr("Strip") : page.fit === "whole" ? qsTr("Whole") : qsTr("Wide")
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("Menu")
            }
        ]
        onWent: part => page.go(Math.round(part * (page.count - 1)))
        onPicked: id => {
            slider.close();
            if (id === "marks")
                page.mark();
            else if (id === "fit")
                page.look({
                    fit: Reading.after(page.fits.map(f => f.id), page.fit)
                });
            else
                page.openMenu();
        }
    }
}
