pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

TestCase {
    id: tc

    name: "SableHub"
    when: windowShown

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        // Made once the stub's model has a row, and so its roles; the
        // shell's always has them.
        Loader {
            id: scene

            active: false
            sourceComponent: Item {
                property alias page: hubPage
                property alias peek: hubPeek

                width: 720
                height: 720

                MarathonHub {
                    id: hubPage

                    width: 720
                    height: 604
                }

                MarathonPeek {
                    id: hubPeek

                    visible: false
                }
            }
        }
    }

    readonly property MarathonHub page: scene.item?.page ?? null
    readonly property MarathonPeek peek: scene.item?.peek ?? null
    property Item list
    property Item hub

    SignalSpy {
        id: framesAsked
        target: tc.page
        signalName: "framesRequested"
    }
    SignalSpy {
        id: peekFramesAsked
        target: tc.peek
        signalName: "framesRequested"
    }

    function add(appId, title, body, minutesAgo, more) {
        NotificationService.addNotification(appId, title, body, "");
        const row = NotificationService.count - 1;
        NotificationService.setProperty(row, "timestamp", Date.now() - minutesAgo * 60000);
        for (const role in more || {})
            NotificationService.setProperty(row, role, more[role]);
    }

    function initTestCase() {
        add("messages", "Alex", "Dinner at 6?", 2);
        scene.active = true;
        hub = findChild(page, "sableHub");
        list = findChild(page, "sableHubList");
        win.requestActivate();
        tryVerify(() => win.active);
    }

    function init() {
        hub.pointed = -1;
        hub.reset();
        hub.show("", "");
        settled();
        SableLook.prioritySenders = [];
        SableLook.groupsSenders = true;
        ContactsManager.people = ({});
        SettingsManagerCpp.store = ({});
        NotificationService.clear();
        NotificationService.notifications = [];
        NotificationService.read = [];
        NotificationService.clicked = [];
        NotificationService.dismissed = [];
        NotificationService.replies = [];
        NotificationService.triggered = [];
        NavigationRouter.deepLinks = [];
        UIStore.searchOpen = false;
        AppModel.names = {
            "messages": "Messages",
            "email": "Mail",
            "phone": "Phone",
            "calendar": "Calendar"
        };
        peek.visible = false;
        framesAsked.clear();
        peekFramesAsked.clear();
        add("calendar", "Design review", "Invitation", 60, {
            "isRead": true
        });
        add("messages", "Alex", "Dinner at 6?", 2);
        add("phone", "Missed Call", "From: Priya", 30, {
            "icon": "phone-x"
        });
        add("email", "Morgan", "Project update", 10);
        page.refreshSources();
        tryCompare(list, "count", 4);
        waitForRendering(list);
    }

    function titles() {
        const out = [];
        for (let i = 0; i < list.count; ++i)
            out.push(list.itemAtIndex(i).title);
        return out;
    }

    // Once the list has slid to where it goes.
    function settled() {
        const sheet = findChild(hub, "hubSheet");
        tryVerify(() => sheet.contentX === sheet.target);
    }

    function tap(name) {
        settled();
        const item = findChild(hub, name);
        verify(item, name);
        mouseClick(item);
    }

    // The panel row on screen with this label.
    function tapRow(panelName, label) {
        settled();
        const found = [];
        const look = item => {
            if (item.label === label && item.iconName !== undefined)
                found.push(item);
            for (const child of item.children)
                look(child);
        };
        look(findChild(hub, panelName));
        compare(found.length, 1, label);
        waitForRendering(found[0]);
        mouseClick(found[0]);
    }

    function test_keysMoveThroughTheList() {
        for (let i = 0; i < 20; i++)
            add("messages", "Person " + i, "Hello " + i, i);
        tryVerify(() => list.count === 24);
        list.currentIndex = 0;
        list.forceActiveFocus();
        keyClick(Qt.Key_B);
        compare(list.currentIndex, 23);
        keyClick(Qt.Key_T);
        compare(list.currentIndex, 0);
        keyClick(Qt.Key_Space);
        const page = list.currentIndex;
        verify(page > 2 && page < 23, page);
        keyClick(Qt.Key_Space, Qt.ShiftModifier);
        verify(list.currentIndex < page);
        const read = NotificationService.read.length;
        keyClick(Qt.Key_U);
        compare(NotificationService.read.length, read + 1);
    }

    function test_listsEverythingNewestFirst() {
        compare(titles(), ["Alex", "Morgan", "Missed Call", "Design review"]);
        verify(findChild(list.itemAtIndex(0), "unreadEdge").visible);
        verify(!findChild(list.itemAtIndex(3), "unreadEdge").visible);
        compare(findChild(list.itemAtIndex(2), "rowGlyph").name, "phone-x");
        verify(Qt.colorEqual(findChild(list.itemAtIndex(2), "rowGlyph").color, SableLook.alert));
        verify(!findChild(page, "hubList").visible);
    }

    function test_tabsNarrowTheList() {
        tap("tabUnread");
        tryCompare(list, "count", 3);
        tap("tabMail");
        tryCompare(list, "count", 1);
        tryVerify(() => titles()[0] === "Morgan");
        tap("tabPriority");
        tryCompare(list, "count", 0);
        tryVerify(() => findChild(hub, "hubEmpty").visible);
        // Back leads to the whole list first.
        verify(page.closeOverlay());
        tryCompare(list, "count", 4);
        verify(!page.closeOverlay());
    }

    function test_accountsPanelPicksAnAccount() {
        tap("hubAccounts");
        verify(page.overlayOpen);
        tapRow("hubAccountsPanel", "Phone");
        verify(!page.overlayOpen);
        compare(page.filterApp, "phone");
        compare(findChild(hub, "hubHeading").text, "Phone");
        tryCompare(list, "count", 1);
    }

    function test_besideAPanelATapClosesIt() {
        tap("hubAccounts");
        verify(hub.accountsOpen);
        // The list lies aside, over the edge.
        tryCompare(findChild(hub, "hubSheet"), "contentX", 0);
        mouseClick(hub, 700, 300);
        verify(!hub.accountsOpen);
        compare(NotificationService.clicked, []);
    }

    function drag(from, to) {
        mousePress(hub, from, 300);
        for (let i = 1; i <= 10; ++i)
            mouseMove(hub, from + (to - from) * i / 10, 300, 16);
        // Held still: where it is let go counts, not the speed.
        wait(150);
        mouseRelease(hub, to, 300);
    }

    // A drag right slides the list off the accounts, with the finger.
    function test_aDragRightShowsTheAccounts() {
        const sheet = findChild(hub, "hubSheet");
        const panel = findChild(hub, "hubAccountsPanel");
        verify(!panel.visible);
        mousePress(hub, 200, 300);
        for (let x = 210; x <= 400; x += 10)
            mouseMove(hub, x, 300, 16);
        verify(sheet.contentX < sheet.shut - 100, "follows the finger");
        verify(panel.visible);
        compare(panel.mapToItem(hub, 0, 0).x, 0);
        wait(150);
        mouseRelease(hub, 400, 300);
        verify(hub.accountsOpen);
        tryCompare(sheet, "contentX", 0);
        compare(NotificationService.clicked, []);
        drag(600, 300);
        verify(!hub.accountsOpen);
        tryCompare(sheet, "contentX", sheet.shut);
        verify(!panel.visible);
    }

    function test_aShortDragSlidesBack() {
        const sheet = findChild(hub, "hubSheet");
        drag(200, 270);
        verify(!hub.accountsOpen);
        tryCompare(sheet, "contentX", sheet.shut);
    }

    // Shut, a drag left is not the Hub's: the pages take it.
    function test_aDragLeftIsLeftToThePages() {
        const sheet = findChild(hub, "hubSheet");
        drag(500, 200);
        compare(sheet.contentX, sheet.shut);
        verify(!hub.menuOpen);
    }

    function test_theMenuSlidesInAndADragPutsItAway() {
        const sheet = findChild(hub, "hubSheet");
        tap("hubMore");
        verify(hub.menuOpen);
        tryCompare(sheet, "contentX", sheet.shut + hub.menuWidth);
        compare(findChild(hub, "hubMenu").mapToItem(hub, 0, 0).x, 720 - hub.menuWidth);
        drag(100, 300);
        verify(!hub.menuOpen);
        verify(!hub.accountsOpen);
        tryCompare(sheet, "contentX", sheet.shut);
    }

    function test_theTrackpadPicksAnAccount() {
        compare(hub.trackpadStep(-1, 0), 0);
        verify(hub.accountsOpen);
        compare(hub.pointedAccount, 0);
        for (let i = 0; i < 4; ++i)
            hub.trackpadStep(0, 1);
        hub.trackpadActivate();
        compare(page.filterApp, "phone");
        verify(!hub.accountsOpen);
        hub.trackpadStep(-1, 0);
        hub.trackpadStep(1, 0);
        verify(!hub.accountsOpen);
    }

    // One person's text, chat and mails have one row, whichever app they are
    // in, until the owner wants each.
    // The Q25 and Titan 2 are square; a Pixel 7 is the same width in design
    // units and more than twice as tall.
    function test_whatAPersonSentIsOneRowOnATallPhone() {
        const window = () => [win.height, scene.item.height, page.height];
        const before = window();
        win.height = scene.item.height = 1560;
        page.height = 1444;
        tryCompare(win.contentItem, "height", 1560);
        test_whatAPersonSentIsOneRow();
        [win.height, scene.item.height, page.height] = before;
    }

    function test_whatAPersonSentIsOneRow() {
        const now = Date.now();
        const note = (id, appId, title, minutesAgo, more) => Object.assign({
                "id": id,
                "appId": appId,
                "title": title,
                "body": "Body " + id,
                "timestamp": now - minutesAgo * 60000,
                "read": false
            }, more);
        NotificationService.clear();
        // The stub counts its ids from 1.
        const notes = [note(1, "messages", "Alex", 9, {
                "tag": "sms:7",
                "replyTarget": "+14155550142"
            }), note(2, "messages", "Alex", 8, {
                "tag": "sms:7",
                "replyTarget": "+14155550142"
            }), note(3, "deckard.com.whatsapp", "Alex (2 messages)", 7), note(4, "email", "Alex Kim", 6, {
                "sender": "alex@example.com"
            }), note(5, "email", "Alex", 5, {
                "sender": "someone@example.org"
            }), note(6, "phone", "Alex", 4), note(7, "updates", "Update ready", 3), note(8, "updates", "Update ready", 2)];
        notes.forEach(n => add(n.appId, n.title, n.body, (now - n.timestamp) / 60000));
        ContactsManager.people = {
            "+14155550142": 1,
            "alex@example.com": 1,
            "Alex": 1
        };
        NotificationService.notifications = notes;
        const ids = () => Array.from({
                "length": list.count
            }, (_, i) => list.itemAtIndex(i)?.notifId);
        // A mail that only bears the name, a call and notices stay apart.
        tryVerify(() => String(ids()) === "8,7,6,5,4");
        waitForRendering(list);
        compare(list.itemAtIndex(4).messages, 4);

        // Opening it asks which; the two texts are one chat.
        hub.open(4, "email");
        verify(hub.menuOpen);
        compare(hub.menu.items.map(item => item.label), ["Body 4", "Body 3", "Body 2"]);
        tapRow("hubMenu", "Body 2");
        compare(NotificationService.clicked, [2]);
        compare(NotificationService.read, [2, 1]);

        // An account has what is its own, though the newest is elsewhere.
        hub.show("", "messages");
        tryVerify(() => String(ids()) === "2");
        hub.show("", "");
        tryVerify(() => String(ids()) === "8,7,6,5,4");

        // What is done to the row is done to all of it.
        waitForRendering(list);
        hub.openActions(list.itemAtIndex(4));
        tapRow("hubMenu", "Delete");
        compare(NotificationService.dismissed, [4, 3, 2, 1]);

        tap("hubMore");
        tapRow("hubMenu", "Show every message");
        compare(SettingsManagerCpp.store["sable/hubGroupSenders"], false);
        tryCompare(list, "count", 8);
        tap("hubMore");
        tapRow("hubMenu", "Group by sender");
        tryCompare(list, "count", 5);
    }

    function test_tapOpensAndMarksRead() {
        const row = list.itemAtIndex(1);
        mouseClick(row);
        compare(NotificationService.clicked, [row.notifId]);
        compare(NotificationService.read, [row.notifId]);
    }

    function test_holdingARowOffersItsActions() {
        const row = list.itemAtIndex(0);
        const id = row.notifId;
        mousePress(row);
        tryVerify(() => hub.menuOpen);
        mouseRelease(row);
        // The hold is not also a tap.
        compare(NotificationService.clicked, []);
        tapRow("hubMenu", "Delete");
        compare(NotificationService.dismissed, [id]);
        verify(!hub.menuOpen);
    }

    function test_priorityKeepsAPickedSender() {
        hub.openActions(list.itemAtIndex(0));
        tapRow("hubMenu", "Add to Priority");
        compare(SettingsManagerCpp.store["sable/hubPriority"], '["messages|Alex"]');
        tap("tabPriority");
        tryCompare(list, "count", 1);
        hub.openActions(list.itemAtIndex(0));
        tapRow("hubMenu", "Remove from Priority");
        tryCompare(list, "count", 0);
    }

    function test_reply() {
        const row = list.itemAtIndex(0);
        hub.openActions({
            "notifId": row.notifId,
            "appId": row.appId,
            "title": row.title,
            "isRead": false,
            "ongoing": false,
            "actions": [
                {
                    "key": "inline-reply",
                    "label": "Reply"
                }
            ]
        });
        tapRow("hubMenu", "Reply");
        const field = findChild(hub, "hubReplyField");
        verify(field.activeFocus);
        keyClick("o");
        keyClick("k");
        keyClick(Qt.Key_Return);
        compare(NotificationService.replies, [row.notifId + ":ok"]);
        compare(hub.replyTo, null);
    }

    function test_ongoingCannotBeDeleted() {
        NotificationService.setProperty(1, "ongoing", true);
        hub.openActions(list.itemAtIndex(0));
        verify(!hub.menu.items.some(item => item.label === "Delete"));
    }

    function test_selectSeveral() {
        tap("hubSelect");
        const first = list.itemAtIndex(0).notifId, second = list.itemAtIndex(1).notifId;
        mouseClick(list.itemAtIndex(0));
        mouseClick(list.itemAtIndex(1));
        compare(NotificationService.clicked, []);
        tap("hubDelete");
        compare(NotificationService.dismissed, [first, second]);
        verify(!hub.selecting);
    }

    function test_actionBar() {
        tap("hubFrames");
        compare(framesAsked.count, 1);
        tap("hubCompose");
        tapRow("hubMenu", "Email");
        compare(NavigationRouter.deepLinks.map(link => link.appId), ["email"]);
        tap("hubMore");
        tapRow("hubMenu", "Hub settings");
        compare(NavigationRouter.deepLinks.map(link => link.appId), ["email", "settings"]);
        tap("hubSearch");
        verify(UIStore.searchOpen);
    }

    function test_trackpadWalksTheRows() {
        compare(hub.trackpadStep(0, 0), 0);
        compare(hub.pointed, 0);
        hub.trackpadStep(0, 1);
        compare(hub.pointed, 1);
        const id = list.itemAtIndex(1).notifId;
        compare(hub.trackpadStep(1, 0), 1);
        hub.trackpadActivate();
        compare(NotificationService.clicked, [id]);
        hub.pointed = -1;
    }

    // The peek uncovers a Hub that lies still, and never rests half way.
    // Everything drawn in the list that says "Today".
    function headings(item) {
        const found = item.text === "Today" && item.visible ? [item] : [];
        return Array.from(item.children).reduce((all, child) => all.concat(headings(child)), found);
    }

    function test_aNewMessageShowsAtOnce() {
        const now = {
            "day": Qt.formatDate(new Date(), "yyyy-MM-dd")
        };
        for (let i = 0; i < 12; ++i)
            add("messages", "Sam " + i, "Earlier", 90 + i, now);
        tryCompare(list, "count", 16);
        waitForRendering(list);
        verify(list.atYBeginning);
        add("messages", "Robin", "Are you there?", 0, now);
        tryCompare(list, "count", 17);
        tryVerify(() => list.itemAtIndex(0) !== null && list.itemAtIndex(0).title === "Robin" && list.itemAtIndex(0).mapToItem(list, 0, 0).y === 0);
        compare(headings(list).length, 0, "today has no heading");
    }

    function test_theTrackpadKeepsItsRow() {
        const title = () => list.itemAtIndex(hub.pointed)?.title ?? "";
        hub.trackpadStep(0, 1);
        hub.trackpadStep(0, 1);
        tryVerify(() => title() !== "");
        const was = title();
        add("messages", "Robin", "Are you there?", 0);
        tryCompare(list, "count", 5);
        tryVerify(() => title() === was);
        NotificationService.remove(NotificationService.count - 1);
        tryCompare(list, "count", 4);
        tryVerify(() => title() === was);
    }

    function test_peekUncoversTheHub() {
        peek.visible = true;
        const peekHub = findChild(peek, "peekHub");
        peek.startPeekGesture(0);
        peek.updatePeekGesture(150);
        verify(peekHub.visible);
        compare(peekHub.mapToItem(peek, 0, 0).x, 0);
        compare(peekHub.width, 720);
        verify(!findChild(peek, "peekIcons").visible);
        // Held, not flung.
        wait(200);
        peek.updatePeekGesture(151);
        peek.endPeekGesture();
        tryCompare(peek, "peekProgress", 0);
        verify(!peek.iconsShown);

        peek.openPeek();
        tryCompare(peek, "peekProgress", 1);
        waitForRendering(peekHub);
        mouseClick(findChild(peekHub, "hubFrames"));
        compare(peekFramesAsked.count, 1);
        peek.closePeek();
        tryCompare(peek, "peekProgress", 0);
    }
}
