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
    readonly property Item hub: list?.parent ?? null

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
        list = findChild(page, "sableHubList");
        win.requestActivate();
        tryVerify(() => win.active);
    }

    function init() {
        hub.reset();
        hub.show("", "");
        SableLook.prioritySenders = [];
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

    function tap(name) {
        const item = findChild(hub, name);
        verify(item, name);
        mouseClick(item);
    }

    // The panel row on screen with this label.
    function tapRow(panelName, label) {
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
        mouseClick(findChild(hub, "hubShade"), 700, 300);
        verify(!hub.accountsOpen);
        compare(NotificationService.clicked, []);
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
    function test_peekUncoversTheHub() {
        peek.visible = true;
        const peekHub = findChild(peek, "peekHub");
        peek.startPeekGesture(0);
        peek.updatePeekGesture(150);
        verify(peekHub.visible);
        compare(peekHub.mapToItem(peek, 0, 0).x, 0);
        compare(peekHub.width, 720);
        verify(!findChild(peek, "peekIcons").visible);
        wait(200);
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
