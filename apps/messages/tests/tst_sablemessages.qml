import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "../sable"
import "../sable/Chats.js" as Chats

// SableOS's Messages at the Zinwa Q25's app size.
TestCase {
    id: suite

    name: "SableMessages"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots
    readonly property real now: Date.now()

    Component {
        id: value
        QtObject {
            property var value: ""
        }
    }
    Component {
        id: deskStub
        Desk {
            id: stubbed
            rules: CallRules {
                store: QtObject {
                    property var value: ""
                }
            }
        }
    }
    Component {
        id: messagesApp
        MessagesApp {
            id: app
            width: 720
            height: 604
            store: QtObject {
                property var value: "{}"
            }
            Component.onCompleted: desk = deskStub.createObject(app, {
                host: app
            })
        }
    }

    function talk(id, name, number, last, minutes, unread) {
        return {
            id: id,
            contactName: name,
            contactNumber: number,
            lastMessage: last,
            lastTimestamp: now - minutes * 60000,
            unreadCount: unread || 0
        };
    }

    function init() {
        const day = 1440;
        Sms.reset([talk("alex", "", "+12125550142", "Dinner at 6? I can book a table.", 5, 1), talk("jamie", "", "7185550102", "Thanks, see you tomorrow.", 60, 2), talk("dad", "", "+12125550177", "Call when you land", 2 * day), talk("bank", "BANK", "BANK", "Your code is 402913", 3 * day), talk("library", "", "+12125550100", "Your card expires in 30 days", 12 * day)], {
            alex: [
                {
                    id: 1,
                    text: "Are you free tonight?",
                    timestamp: now - 1450 * 60000,
                    isOutgoing: false
                },
                {
                    id: 2,
                    text: "Yes, after five. The place by the river has a good menu: https://www.riverside.example/menu.",
                    timestamp: now - 9 * 60000,
                    isOutgoing: true
                },
                {
                    id: 3,
                    text: "Dinner at 6? I can book a table.",
                    timestamp: now - 5 * 60000,
                    isOutgoing: false
                }
            ]
        });
        Contacts.log = [];
        Contacts.contacts = [["Alex Rivera", "+1 212 555 0142"], ["Jamie Lee", "+1 718 555 0102"], ["Dad", "+1 212 555 0177"], ["Priya Nair", "+1 347 555 0155"]].map((p, i) => ({
                    id: i + 1,
                    name: p[0],
                    phone: p[1]
                }));
        Telephony.hasModem = true;
        Telephony.sims = [];
        Telephony.textsSim = Telephony.dataSim = 1;
        Navigation.launches = [];
        Clipboard.text = "";
    }

    function makeApp() {
        const app = createTemporaryObject(messagesApp, suite);
        waitFor(app, "chatsPage");
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function waitFor(app, name) {
        tryVerify(() => app.pageStack.currentPage !== null && app.pageStack.currentPage.objectName === name && !app.pageStack.busy, 5000, name);
        return app.pageStack.currentPage;
    }

    function openFirst(app) {
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        const page = waitFor(app, "chatPage");
        tryVerify(() => findChild(page, "input").activeFocus);
        return page;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(350);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function type(text) {
        for (const c of text)
            keyClick(c);
    }

    function pick(page, name) {
        const at = page.menu.items.findIndex(i => i.name === name);
        verify(at >= 0, name + " in " + page.menu.items.map(i => i.name));
        for (let i = 0; i < at; ++i)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
    }

    function test_chatsAreNamedByTheAddressBook() {
        const page = makeApp().pageStack.currentPage;
        compare(page.rows.map(r => r.name), ["Alex Rivera", "Jamie Lee", "Dad", "BANK", "+12125550100"]);
        compare(page.unread, 3);
        shot(page, "messages-chats");
    }

    function test_typingFindsChatsWordsAndPeople() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        type("code");
        compare(page.rows.map(r => r.name), ["BANK"]);
        keyClick(Qt.Key_Escape);
        compare(page.rows.length, 5);
        type("pr");
        compare(page.rows.map(r => r.name), ["Priya Nair"]);
        shot(app, "messages-search");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        compare(waitFor(app, "chatPage").number, "+1 347 555 0155");
    }

    function test_writeAndSendWithoutTouch() {
        const app = makeApp();
        const page = openFirst(app);
        compare(page.name, "Alex Rivera");
        compare(Sms.read, ["alex"]);
        type("ok");
        keyClick(Qt.Key_Return, Qt.ShiftModifier);
        type("bye");
        shot(app, "messages-chat");
        keyClick(Qt.Key_Return);
        compare(Sms.sent, [
            {
                recipient: "+12125550142",
                text: "ok\nbye"
            }
        ]);
        compare(findChild(page, "input").text, "ok\nbye");
        Sms.messageSent("+12125550142", now);
        compare(findChild(page, "input").text, "");
        compare(app.drafts.alex, undefined);
    }

    function test_aTextForLater() {
        const page = openFirst(makeApp());
        page.askWhen();
        verify(!page.menu.open); // Nothing written.
        const names = from => page.laterTimes(from).map(t => t.name);
        compare(names(new Date(2026, 11, 31, 9, 0)), ["In an hour", "This evening", "Tomorrow morning", "Tomorrow evening"]);
        compare(names(new Date(2026, 11, 31, 17, 30)), ["In an hour", "Tomorrow morning", "Tomorrow evening"]);
        compare(page.laterTimes(new Date(2026, 11, 31, 9, 0))[2].at, new Date(2027, 0, 1, 8, 0).getTime());

        type("happy new year");
        page.askWhen();
        verify(page.menu.open);
        page.menu.items.find(i => i.name.startsWith("Tomorrow morning")).act();
        compare(Sms.sent, []);
        compare(Sms.later.length, 1);
        compare(Sms.later[0].text, "happy new year");
        verify(Sms.later[0].at > Date.now());
        compare(findChild(page, "input").text, "");
        const last = () => page.messages[page.messages.length - 1];
        compare(last().status, "later");
        compare(page.dayOf(last()), "Tomorrow");

        page.change(last());
        compare(findChild(page, "input").text, "happy new year");
        verify(last().status !== "later");
        page.sendLater(Date.now() - 1);
        verify(findChild(page, "problem").visible);
        compare(Sms.later.length, 1);
        page.sendLater(Date.now() + 60000);
        page.sendNow(last());
        compare(Sms.sent.length, 1);
        compare(Sms.sent[0].text, "happy new year");
        verify(last().status !== "later");
    }

    function wheelIn(item) {
        for (const child of item.children) {
            const found = child._formatTime !== undefined ? child : wheelIn(child);
            if (found)
                return found;
        }
        return null;
    }

    function test_aTextForAnotherDay() {
        const app = makeApp();
        const page = openFirst(app);
        type("see you");
        page.pickDay();
        tryVerify(() => app.pageStack.currentPage !== page && !app.pageStack.busy);
        const day = app.pageStack.currentPage;
        const there = new Date(2031, 4, 6);
        day.date = there;
        day.accept();
        tryVerify(() => app.pageStack.currentPage !== day && app.pageStack.currentPage !== page && !app.pageStack.busy);
        const time = app.pageStack.currentPage;
        // The wheel itself, as a finger turns it.
        const wheel = wheelIn(time);
        wheel.hour = 7;
        wheel.minute = 15;
        time.accept();
        tryCompare(Sms.later, "length", 1);
        compare(Sms.later[0].at, new Date(2031, 4, 6, 7, 15).getTime());
    }

    function test_aFailureKeepsTheText() {
        const page = openFirst(makeApp());
        type("ok");
        keyClick(Qt.Key_Return);
        Sms.sendFailed("+12125550142", "network");
        verify(findChild(page, "problem").text.indexOf("No mobile network") >= 0);
        compare(findChild(page, "input").text, "ok");
        verify(page.canSend);
    }

    function test_aFailedTextIsInTheChat() {
        const page = openFirst(makeApp());
        type("ok");
        keyClick(Qt.Key_Return);
        Sms.messages = {
            alex: [
                {
                    id: 9,
                    text: "ok",
                    timestamp: now,
                    isOutgoing: true,
                    status: "failed"
                }
            ]
        };
        Sms.sendFailed("+12125550142", "failed");
        compare(page.messages.length, 1);
        compare(findChild(page, "input").text, "");
        verify(findChild(page, "problem").visible);
    }

    function test_noSimSaysSo() {
        Telephony.hasModem = false;
        const page = openFirst(makeApp());
        verify(findChild(page, "problem").visible);
        type("ok");
        keyClick(Qt.Key_Return);
        compare(Sms.sent, []);
    }

    function test_upReachesTheMessages() {
        const app = makeApp();
        const page = openFirst(app);
        keyClick(Qt.Key_Up);
        const list = findChild(page, "messages");
        compare(list.currentIndex, 2);
        keyClick(Qt.Key_Up);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Menu);
        compare(page.menu.items.map(i => i.name), ["riverside.example/menu", "Copy", "Forward", "Delete message"]);
        shot(app, "messages-menu");
        pick(page, "Copy");
        verify(Clipboard.text.indexOf("Yes, after five") === 0);
        // Back down, and typing writes again.
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        tryVerify(() => findChild(page, "input").activeFocus);
        keyClick(Qt.Key_Up);
        type("hi");
        compare(findChild(page, "input").text, "hi");
    }

    function test_forwardTakesTheTextToANewMessage() {
        const app = makeApp();
        const page = openFirst(app);
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return);
        pick(page, "Forward");
        waitFor(app, "newChatPage");
        type("dad");
        shot(app, "messages-new");
        keyClick(Qt.Key_Return);
        const next = waitFor(app, "chatPage");
        compare(next.conversation.id, "dad");
        compare(findChild(next, "input").text, "Dinner at 6? I can book a table.");
    }

    function test_aNumberNobodyHas() {
        const app = makeApp();
        keyClick(Qt.Key_N, Qt.ControlModifier);
        const page = waitFor(app, "newChatPage");
        tryVerify(() => findChild(page, "to").activeFocus);
        type("6465550119");
        keyClick(Qt.Key_Return);
        compare(waitFor(app, "chatPage").number, "6465550119");
    }

    function test_deleteAMessageWaits() {
        const page = openFirst(makeApp());
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Delete);
        compare(Sms.deletedMessages, []);
        tryCompare(Sms, "deletedMessages", [3], 8000);
        compare(page.messages.length, 2);
    }

    function test_aFailedPictureGoesAgain() {
        const app = makeApp();
        Sms.messages = {
            alex: [
                {
                    id: 9,
                    text: "Here",
                    timestamp: now - 1000,
                    isOutgoing: true,
                    status: "failed",
                    attachments: [
                        {
                            id: 4,
                            contentType: "image/jpeg",
                            name: "a.jpg"
                        }
                    ]
                }
            ]
        };
        openFirst(app);
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return);
        compare(Sms.sentMms.length, 1);
        compare(Sms.sentMms[0].attachments[0].filePath, "/cache/mms/4/a.jpg");
        compare(Sms.deletedMessages, [9]);
    }

    function test_picturesGoAsMms() {
        const page = openFirst(makeApp());
        page.attachments = [
            {
                contentType: "image/jpeg",
                filePath: "/p/a.jpg",
                name: "a.jpg"
            }
        ];
        compare(findChild(page, "count").text, "MMS");
        keyClick(Qt.Key_Return);
        compare(Sms.sentMms.length, 1);
        compare(page.attachments, []);
    }

    function test_blockingMovesTheChatAway() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Menu);
        shot(app, "messages-rowmenu");
        pick(page, "Block");
        compare(app.desk.rules.numbers, ["7185550102"]);
        compare(page.rows.map(r => r.name).indexOf("Jamie Lee"), -1);
        compare(page.unread, 1);
        page.show("blocked");
        compare(page.rows.map(r => r.name), ["Jamie Lee"]);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Menu);
        pick(page, "Unblock");
        compare(page.rows, []);
        shot(app, "messages-blocked");
    }

    function test_archiveAndPin() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        app.setPinned("dad", true);
        compare(page.rows[0].name, "Dad");
        app.setArchived("alex", true);
        keyClick(Qt.Key_Right);
        compare(page.view, "archive");
        compare(page.rows.map(r => r.name), ["Alex Rivera"]);
        keyClick(Qt.Key_Left);
        compare(page.view, "chats");
    }

    function test_aSenderNameCannotBeCalledOrBlocked() {
        const app = makeApp();
        compare(app.desk.numberActions("BANK", "BANK"), []);
        app.openConversation(app.conversations[3]);
        verify(!waitFor(app, "chatPage").canCall);
    }

    function test_callsGoThroughPhone() {
        const app = makeApp();
        const page = openFirst(app);
        mouseClick(findChild(page, "titleIcon"));
        compare(Navigation.launches[0].route, "/call");
    }

    function test_whenAndLinks() {
        const at = new Date(2026, 11, 23, 12);
        const en = Qt.locale("en_US");
        compare(Chats.when(new Date(2026, 11, 21, 9).getTime(), at, en), "Mon");
        compare(Chats.when(new Date(2026, 11, 14, 9).getTime(), at, en), "Dec 14");
        compare(Chats.when(new Date(2025, 11, 14, 9).getTime(), at, en), "Dec 14, 2025");
        compare(Chats.links("See https://a.example/b, https://a.example/b and http://c.example."), ["https://a.example/b", "http://c.example"]);
    }

    function test_oneSimsChats() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Google Fi"
            },
            {
                slot: 2,
                operator: "Infimobile"
            }
        ];
        Sms.conversations = Sms.conversations.map((c, i) => Object.assign({}, c, {
                sim: i === 0 ? 2 : 1
            }));
        const app = makeApp();
        const chats = app.pageStack.currentPage;
        const all = chats.rows.length;
        verify(all > 1);
        chats.mainMenu();
        pick(chats, "Show chats of");
        pick(chats, "SIM 2");
        compare(chats.rows.length, 1);
        chats.simShown = 0;
        compare(chats.rows.length, all);
    }

    function test_aSimWithoutServiceSaysSo() {
        const sims = [
            {
                slot: 1,
                name: "Work",
                registered: false,
                service: "none"
            },
            {
                slot: 2,
                name: "Personal",
                registered: false,
                service: "wifi"
            }
        ];
        Telephony.sims = sims;
        const app = makeApp();
        const page = openFirst(app);
        page.otherSim = 1;
        type("yes");
        keyClick(Qt.Key_Return);
        compare(Sms.sent, []);
        compare(page.menu.title, "Work has no service");
        pick(page, "Use Personal");
        compare(Sms.sent.length, 1);
        compare(Sms.sent[0].sim, 2);

        // Over Wi-Fi go texts, not pictures.
        page.pendingText = "";
        page.attachments = [
            {
                contentType: "image/png",
                filePath: "/p.png",
                name: "p.png"
            }
        ];
        page.send();
        compare(page.attachments.length, 1);
        verify(page.problem.indexOf("mobile network") > 0);
    }

    function test_aPictureThatWaits() {
        const bubble = createTemporaryObject(Qt.createComponent(Qt.resolvedUrl("../sable/Bubble.qml")), suite, {
            width: 400,
            message: {
                text: "",
                status: "waiting",
                isOutgoing: false,
                timestamp: 0,
                attachments: []
            }
        });
        compare(findChild(bubble, "messageText").text, "Picture message");
        compare(findChild(bubble, "foot").text, "Waiting for the mobile network");
    }

    function test_theSimForTexts() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Google Fi"
            },
            {
                slot: 2,
                operator: "Infimobile"
            }
        ];
        const app = makeApp();
        const chats = app.pageStack.currentPage;
        chats.mainMenu();
        pick(chats, "SIM for texts");
        pick(chats, "Ask every time");
        compare(Telephony.textsSim, 0);

        // Nothing says which SIM: it asks, and the text goes by the one picked.
        const page = openFirst(app);
        compare(page.sim, 0);
        type("yes");
        keyClick(Qt.Key_Return);
        compare(Sms.sent, []);
        compare(page.menu.title, "Send with");
        pick(page, "SIM 2 · Infimobile");
        compare(Sms.sent, [
            {
                recipient: "+12125550142",
                text: "yes",
                sim: 2
            }
        ]);
        shot(app, "sim");

        // The button picks the other one.
        const button = findChild(page, "simButton");
        verify(button.visible);
        mouseClick(button);
        compare(page.sim, 1);
        // Pictures go by the chat's SIM too, not by the one for data.
        Telephony.dataSim = 2;
        page.attachments = [
            {
                contentType: "image/png",
                filePath: "/p.png",
                name: "p.png"
            }
        ];
        compare(page.sim, 1);
        // The text above went.
        page.pendingText = "";
        page.send();
        compare(Sms.sentMms.map(m => m.sim), [1]);
        // The one for new chats is no matter to a chat with one picked.
        Telephony.textsSim = 2;
        compare(page.sim, 1);
        mouseClick(button);
        compare(page.sim, 2);
    }
}
