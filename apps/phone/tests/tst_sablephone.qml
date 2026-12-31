import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "../sable"
import "../sable/People.js" as People

// SableOS's Phone at the Zinwa Q25's app size.
TestCase {
    id: suite

    name: "SablePhone"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    Component {
        id: deskStub
        Desk {
            rules: CallRules {
                store: QtObject {
                    property var value: ""
                }
            }
            speedStore: QtObject {
                property var value: "{}"
            }
            voicemailStore: QtObject {
                property var value: ""
            }
        }
    }
    Component {
        id: phoneApp
        PhoneApp {
            id: app
            width: 720
            height: 604
            callLogSeen: QtObject {
                property var value: 0
            }
            Component.onCompleted: desk = deskStub.createObject(app, {
                host: app
            })
        }
    }

    readonly property var people: [["Ada Lovelace", "+44 20 7946 0001"], ["Alex Rivera", "+1 212 555 0142"], ["Ana Ortiz", "646 555 0119"], ["Book club", "555 0101"], ["Carla Mendes", "+1 917 555 0133"], ["Dad", "+1 212 555 0177"], ["Émile Roux", "+33 1 23 45 67 89"], ["Grace Hopper", "+1 415 555 0142"], ["Jamie Lee", "+1 718 555 0102"], ["Priya Nair", "+1 347 555 0155"], ["Sam Okafor", "+1 212 555 0160"], ["Tom Weller", "+1 203 555 0171"], ["Zoe Quinn", "+1 212 555 0188"], ["3 Guys Pizza", "+1 212 555 0199"]]

    function init() {
        Telephony.reset();
        Contacts.reset();
        CallHistory.reset();
        Permissions.reset();
        Navigation.reset();
        Contacts.contacts = people.map((p, i) => ({
                    id: i + 1,
                    name: p[0],
                    phone: p[1],
                    email: "",
                    favorite: p[0] === "Dad"
                }));
        const noon = new Date();
        noon.setHours(12, 0, 0, 0);
        const midnight = new Date().setHours(0, 0, 0, 0);
        // Today's are of this day, and never still to come, also before noon.
        const ago = (days, minutes) => Math.floor((days > 0 ? noon - days * 86400000 - minutes * 60000 : Math.max(midnight, Math.min(noon, Date.now()) - minutes * 60000)) / 1000);
        const call = (id, number, type, at, duration) => ({
                    id: id,
                    number: number,
                    contactName: "Unknown",
                    type: type,
                    timestamp: at,
                    duration: duration || 0
                });
        CallHistory.history = [call(9, "3475550155", "missed", ago(0, 0)), call(8, "+13475550155", "missed", ago(0, 4)), call(7, "+18005550100", "blocked", ago(0, 30)), call(6, "+12125550142", "outgoing", ago(1, 0), 245), call(5, "+12125550177", "incoming", ago(1, 90), 720), call(4, "+12125550177", "incoming", ago(3, 0), 61), call(3, "", "missed", ago(9, 0)), call(2, "+16465550100", "rejected", ago(9, 5))];
    }

    function makeApp() {
        const app = createTemporaryObject(phoneApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && app.pageStack.currentPage.objectName === "phonePage" && !app.pageStack.busy);
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(350);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function texts(item, name) {
        const out = [];
        const walk = i => {
            if (i.objectName === name && i.visible)
                out.push(i.text);
            for (let n = 0; i.children && n < i.children.length; ++n)
                walk(i.children[n]);
        };
        walk(item);
        return out;
    }

    function menuPick(page, name) {
        const items = page.menu.items;
        const i = items.findIndex(x => x.name === name);
        verify(i >= 0, name + " in " + items.map(x => x.name));
        page.menu.pick(i);
    }

    function test_callsByDay() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        tryCompare(app, "missedCount", 0);
        const list = findChild(page, "calls");
        tryCompare(list, "count", 7);
        compare(page.rows[0].ids, [9, 8]);
        compare(page.rows[0].name, "Priya Nair");
        tryVerify(() => texts(page, "headingText").indexOf("Yesterday") >= 0);
        verify(texts(page, "headingText").indexOf("Today") >= 0);
        verify(texts(page, "title").indexOf("Priya Nair (2)") >= 0);
        verify(texts(page, "detail").indexOf("Blocked") >= 0);
        shot(app, "phone-calls");
        keyClick(Qt.Key_Down);
        verify(list.activeFocus);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return);
        compare(Telephony.log, ["dial:3475550155"]);
    }

    function test_lettersSearchPeopleAndCalls() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick("a");
        keyClick("l");
        const search = findChild(page, "searchBar");
        compare(search.text, "al");
        compare(page.rows.map(r => r.contact.name), ["Ada Lovelace", "Alex Rivera"]);
        shot(app, "phone-search");
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(Telephony.log, ["dial:+1 212 555 0142"]);
    }

    function test_backLeavesTheSearch() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick("z");
        compare(page.rows.length, 1);
        keyClick(Qt.Key_Escape);
        compare(findChild(page, "searchBar").text, "");
        compare(page.rows.length, 7);
        keyClick("d");
        compare(findChild(page, "searchBar").text, "d");
    }

    function test_heldLetterCallsItsSpeedDial() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        app.desk.setSpeedKey("m", "+12125550177", "Dad");
        keyPress("m");
        const search = findChild(page, "searchBar");
        compare(search.text, "m");
        // As a held key repeats.
        verify(search.hold({
            isAutoRepeat: true,
            text: "m"
        }));
        compare(search.text, "");
        compare(Telephony.log, ["dial:+12125550177"]);
    }

    function test_speedDialIsSetFromACall() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        page.rowMenu(page.rows[2]);
        compare(page.menu.title, "Alex Rivera");
        shot(app, "phone-menu");
        menuPick(page, "Speed dial");
        tryVerify(() => app.pageStack.currentPage.objectName === "speedDialPage" && !app.pageStack.busy);
        app.pageStack.currentPage.forceActiveFocus();
        keyClick("x");
        compare(app.desk.speedKeys.x.number, "+12125550142");
        tryVerify(() => app.pageStack.currentPage === page);
    }

    function test_dialPadTypesThePrintedDigits() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick("2");
        compare(page.tab, "pad");
        keyClick("w");
        keyClick("e");
        compare(app.dialedNumber, "212");
        const pad = findChild(page, "dialPad");
        compare(pad.found.map(f => f.contact.name), ["3 Guys Pizza", "Alex Rivera"]);
        shot(app, "phone-dial");
        keyClick(Qt.Key_Backspace);
        compare(app.dialedNumber, "21");
        app.dialedNumber = "0";
        pad.hold("0");
        compare(app.dialedNumber, "+");
        app.dialedNumber = "";
        keyClick(Qt.Key_Return);
        compare(app.dialedNumber, "+12125550142");
        keyClick(Qt.Key_Return);
        compare(Telephony.log, ["dial:+12125550142"]);
    }

    function test_keypadSpellsNames() {
        compare(People.dialMatches(Contacts.contacts, "472", 3).map(f => f.contact.name), ["Grace Hopper"]);
        compare(People.dialMatches(Contacts.contacts, "4", 3), []);
        compare(People.dialMatches(Contacts.contacts, "*#06#", 3), []);
    }

    function test_touchDials() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        mouseClick(findChild(page, "action-pad"));
        compare(page.tab, "pad");
        // The grid lays its keys out with the next frame.
        waitForRendering(app);
        for (const key of ["9", "1", "1"])
            mouseClick(findChild(page, "key-" + key));
        compare(app.dialedNumber, "911");
        mouseClick(findChild(page, "callButton"));
        compare(Telephony.log, ["emergency:911"]);
    }

    function test_twoSims() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Vodafone"
            },
            {
                slot: 2,
                operator: "310260"
            }
        ];
        const app = makeApp();
        const page = app.pageStack.currentPage;
        mouseClick(findChild(page, "action-pad"));
        waitForRendering(app);
        const other = findChild(page, "simButton");
        verify(other.visible);
        app.dialedNumber = "5551234";
        mouseClick(other);
        mouseClick(findChild(page, "callButton"));
        compare(Telephony.log, ["dial2:5551234"]);
        // An emergency call goes by whichever has a network.
        app.dialedNumber = "911";
        verify(!other.visible);
    }

    // Which SIM a number goes by: its own rule, how it starts, the last call.
    Component {
        id: storeComponent

        QtObject {
            property string value
        }
    }

    function test_simRules() {
        const sims = ["aa", "bb"].map((card, i) => ({
                    slot: i + 1,
                    operator: "",
                    name: "",
                    color: 0,
                    card: card
                }));
        Telephony.sims = sims;
        const app = makeApp();
        const rules = app.desk.simRules;
        // dconf answers late to one write after another.
        rules.store = createTemporaryObject(storeComponent, this);
        const usual = Telephony.callsSim;
        compare(app.desk.simFor("+44 20 7946 0000"), usual);
        rules.set({
            start: "+44"
        }, 1);
        rules.set({
            start: "+4420"
        }, 2);
        compare(app.desk.simFor("+44 20 7946 0000"), 2);
        compare(app.desk.simFor("0044 161 496 0000"), 1);
        app.desk.simLines("+44 20 7946 0000", "Ann")[0].act();
        compare(app.desk.simFor("+44 20 7946 0000"), 1);
        app.call("+44 20 7946 0001");
        compare(Telephony.log, ["dial2:+44 20 7946 0001"]);
        // The cards change places: the rule goes with its own.
        Telephony.sims = [Object.assign({}, sims[0], {
                card: "bb"
            }), Object.assign({}, sims[1], {
                card: "aa"
            })];
        compare(app.desk.simFor("+44 20 7946 0001"), 1);
        // One that is gone rules nothing.
        Telephony.sims = [Object.assign({}, sims[0], {
                card: "cc"
            }), sims[1]];
        compare(app.desk.simFor("0044 161 496 0000"), usual);
        Telephony.sims = sims;
        compare(rules.pick("555 0199", null, [
            {
                number: "5550199",
                sim: 2
            }
        ]), usual);
        rules.setAgain(true);
        compare(rules.pick("555 0199", null, [
            {
                number: "5550199",
                sim: 2
            }
        ]), 2);
        rules.set({
            group: "favourites"
        }, 1);
        compare(rules.pick("555 0199", {
            favorite: true
        }, []), 1);
    }

    function test_aSimWithoutServiceOffersTheOther() {
        Telephony.sims = [
            {
                slot: 1,
                name: "Work",
                service: "none"
            },
            {
                slot: 2,
                name: "Personal",
                service: "wifi"
            }
        ];
        const app = makeApp();
        tryVerify(() => !app.pageStack.busy);
        Telephony.log = [];
        app.call("+15550100", 1);
        const menu = app.pageStack.currentPage.menu;
        compare(Telephony.log, []);
        compare(menu.title, "Work has no service");
        app.call("+15550100", 2);
        verify(Telephony.log.length > 0);
    }

    function test_simRulesPage() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "",
                name: "Personal",
                color: 0,
                card: "aa"
            },
            {
                slot: 2,
                operator: "",
                name: "Work",
                color: 0,
                card: "bb"
            }
        ];
        const app = makeApp();
        const rules = app.desk.simRules;
        // dconf answers late to one write after another.
        rules.store = createTemporaryObject(storeComponent, this);
        const page = app.desk.page("SimRulesPage.qml");
        tryVerify(() => !app.pageStack.busy);
        page.addStart();
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.objectName === "numberDialog");
        const dialog = app.pageStack.currentPage;
        findChild(dialog, "numberField").text = "+49 30";
        dialog.save();
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage === page);
        const list = findChild(page, "rows");
        const at = id => list.shown.findIndex(r => r.id === id);
        verify(at("start+4930") > 0);
        list.press(list.shown[at("start+4930-1")], at("start+4930-1"));
        compare(rules.pick("+49 30 1234567", null, []), 2);
        list.opened = "start+4930";
        list.press(list.shown[at("start+4930-2")], at("start+4930-2"));
        compare(rules.list.length, 0);
    }

    function test_aSimGoesByItsName() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Google Fi",
                name: "Personal",
                color: 1
            },
            {
                slot: 2,
                operator: "310260",
                name: "Work",
                color: 2
            }
        ];
        const app = makeApp();
        const page = app.pageStack.currentPage;
        page.mainMenu();
        menuPick(page, "SIM for calls");
        compare(page.menu.items.map(i => i.name + i.key), ["PersonalNow", "Work", "Ask every time", "Rules for some numbersundefined"]);
    }

    function test_oneSimsCalls() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Google Fi",
                name: "Personal",
                color: 1
            },
            {
                slot: 2,
                operator: "310260"
            }
        ];
        CallHistory.history = CallHistory.history.map((c, i) => Object.assign({}, c, {
                sim: i === 0 ? 2 : 1
            }));
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const all = page.rows.length;
        verify(all > 1);
        page.mainMenu();
        menuPick(page, "Show calls of");
        compare(page.menu.items.map(i => i.name + i.key), ["AllNow", "Personal", "SIM 2"]);
        menuPick(page, "SIM 2");
        compare(page.rows.length, 1);
        page.simShown = 0;
        compare(page.rows.length, all);
    }

    function test_theSimForCalls() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Google Fi"
            },
            {
                slot: 2,
                operator: "310260"
            }
        ];
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const row = page.rows.find(r => r.number !== "");
        // The other SIM for one call.
        page.rowMenu(row);
        menuPick(page, "Call with SIM 2");
        compare(Telephony.log, ["dial2:" + row.number]);
        app.finishCall();
        tryVerify(() => app.pageStack.currentPage === page && !app.pageStack.busy);

        page.mainMenu();
        menuPick(page, "SIM for calls");
        compare(page.menu.items.map(i => i.name + i.key), ["SIM 1 · Google FiNow", "SIM 2", "Ask every time", "Rules for some numbersundefined"]);
        menuPick(page, "Ask every time");
        compare(Telephony.callsSim, 0);
        page.rowMenu(row);
        verify(!page.menu.items.some(i => i.name === "Call with SIM 2"));
        page.menu.close();
        Telephony.log = [];
        page.open(row);
        compare(Telephony.log, []);
        compare(page.menu.title, "Call with");
        menuPick(page, "SIM 2");
        compare(Telephony.log, ["dial2:" + row.number]);
        app.finishCall();
        tryVerify(() => app.pageStack.currentPage === page && !app.pageStack.busy);
        Telephony.log = [];
        app.call("911");
        compare(Telephony.log, ["emergency:911"]);
    }

    function test_blockFromACall() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        page.rowMenu(page.rows[0]);
        menuPick(page, "Block");
        verify(app.desk.rules.isBlocked("+1 (347) 555-0155"));
        compare(JSON.parse(app.desk.rules.store.value).numbers, ["3475550155"]);
        page.rowMenu(page.rows[0]);
        menuPick(page, "Unblock");
        verify(!app.desk.rules.isBlocked("3475550155"));
        // A hidden number has nothing to block or call.
        page.rowMenu(page.rows.find(r => r.number === ""));
        compare(page.menu.items.map(i => i.name), ["Delete from calls"]);
    }

    function test_ringtonesForEachSim() {
        Telephony.sims = [
            {
                slot: 1,
                operator: "Fi",
                name: "Personal",
                color: 1,
                tone: ""
            },
            {
                slot: 2,
                operator: "T-Mobile",
                name: "Work",
                color: 2,
                tone: "file:///Meridian"
            }
        ];
        const app = makeApp();
        app.desk.page("RingPage.qml", {
            group: "all"
        });
        tryVerify(() => app.pageStack.currentPage.objectName === "ringPage" && !app.pageStack.busy);
        const list = findChild(app.pageStack.currentPage, "rows");
        const row = id => list.rows.find(r => r.id === id);
        compare(list.rows.map(r => r.section), ["Either SIM", "Either SIM", "Personal", "Personal", "Work", "Work"]);
        // The phone's own ringtone is not chosen here, a SIM's is.
        verify(!row("tone0").choices);
        compare(row("vibration0").value, "Long");
        compare(row("tone1").value, "As with either SIM");
        compare(row("tone2").value, "Meridian");
        row("vibration2").choices.find(c => c.name === "None").act();
        compare(Telephony.ringRules[0].vibration, "none");
        compare(Telephony.ringRules[0].slot, 2);
        compare(app.desk.rings.summary("all", []), "Work: Meridian, vibration: None");
        shot(app, "phone-ring-sims");
    }

    function test_blockedCallersPage() {
        const app = makeApp();
        app.desk.rules.block("+13475550155");
        app.desk.rules.block("+18885550100");
        app.desk.rules.blockRange("+1 800");
        app.desk.page("RulesPage.qml");
        tryVerify(() => app.pageStack.currentPage.objectName === "rulesPage" && !app.pageStack.busy);
        const page = app.pageStack.currentPage;
        page.forceActiveFocus();
        page.open(page.rows[1]);
        menuPick(page, "No sound");
        page.open(page.rows[0]);
        menuPick(page, "Block");
        compare(app.desk.rules.hidden, "block");
        compare(app.desk.rules.unknown, "quiet");
        shot(app, "phone-blocked");
        keyClick("r");
        tryVerify(() => app.pageStack.currentPage.objectName === "numberDialog" && !app.pageStack.busy);
        const field = findChild(app.pageStack.currentPage, "numberField");
        tryVerify(() => field.activeFocus);
        keyClick("c");
        keyClick("0");
        keyClick("0");
        compare(field.text, "900");
        shot(app, "phone-block-range");
        keyClick(Qt.Key_Return);
        tryVerify(() => app.pageStack.currentPage === page);
        compare(app.desk.rules.starts, ["+1 800", "900"]);
        // The shell reads the same words.
        const stored = JSON.parse(app.desk.rules.store.value);
        compare(Object.keys(stored).sort(), ["hidden", "numbers", "starts", "unknown"]);
    }

    function test_rulesThatCannotBeReadBlockNobody() {
        const app = makeApp();
        app.desk.rules.store.value = "{oops";
        compare(app.desk.rules.numbers, []);
        compare(app.desk.rules.hidden, "ring");
    }

    function test_voicemailAsksForItsNumberOnce() {
        const app = makeApp();
        app.desk.callVoicemail();
        tryVerify(() => app.pageStack.currentPage.objectName === "numberDialog" && !app.pageStack.busy);
        const field = findChild(app.pageStack.currentPage, "numberField");
        tryVerify(() => field.activeFocus);
        for (const c of "123")
            keyClick(c);
        keyClick(Qt.Key_Return);
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.objectName === "phonePage");
        app.desk.callVoicemail();
        compare(Telephony.log, ["dial:123"]);
    }

    function test_anotherAppFillsTheDialPad() {
        const app = makeApp();
        app.handleRoute("/call", {
            number: "+12125550177"
        });
        compare(app.pageStack.currentPage.tab, "pad");
        compare(app.dialedNumber, "+12125550177");
        compare(Telephony.log, []);
        app.handleRoute("history", {});
        compare(app.pageStack.currentPage.tab, "calls");
    }

    function test_emergencyOnlyHasNoneOfIt() {
        const app = createTemporaryObject(phoneApp, suite, {
            route: "/emergency"
        });
        tryVerify(() => app.pageStack.currentPage !== null);
        verify(app.pageStack.currentPage.objectName !== "phonePage");
    }

    function test_longLogIsQuick() {
        const many = [];
        for (let i = 0; i < 1000; ++i)
            many.push({
                id: i,
                name: "Person " + i,
                phone: "+1212555" + (1000 + i),
                favorite: false
            });
        const calls = [];
        for (let i = 0; i < 500; ++i)
            calls.push({
                id: i,
                number: "212555" + (1000 + i * 2),
                type: "incoming",
                timestamp: 1800000000 - i * 60,
                duration: 1
            });
        const start = Date.now();
        const rows = People.callRows(calls, People.index(many), "");
        verify(Date.now() - start < 1000);
        compare(rows[499].name, "Person 998");
    }
}
