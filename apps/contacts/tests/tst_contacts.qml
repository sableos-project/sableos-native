import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "../sable"
import "../sable/People.js" as People
import "../sable/Merge.js" as Merge

// Contacts at the Zinwa Q25's app size, over Phone's platform stubs.
TestCase {
    id: suite

    name: "Contacts"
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
            orderStore: QtObject {
                property var value: "first"
            }
        }
    }
    Component {
        id: contactsApp
        ContactsApp {
            id: app
            width: 720
            height: 604
            Component.onCompleted: desk = deskStub.createObject(app, {
                host: app
            })
            files: QtObject {
                function ask(method, types, values, done, failed) {
                    if (method === "Files")
                        done(JSON.stringify(suite.files));
                    else if (values[0] === "/broken.vcf")
                        failed();
                    else
                        done(JSON.stringify(suite.inFile));
                }
            }
        }
    }

    readonly property var names: ["Zoe Quinn", "Ada Lovelace", "Alex Rivera", "Ana Ortiz", "Ben Cho", "Book club", "Carla Mendes", "Dad", "Émile Roux", "Farah Aziz", "Grace Hopper", "Hal Finney", "Jamie Lee", "Mei Chen", "Morgan Chen", "Nadia Farouk", "Priya Nair", "Sam Okafor", "Tom Weller", "3 Guys Pizza"]

    function init() {
        Contacts.reset();
        Telephony.reset();
        Navigation.reset();
        Permissions.reset();
        Contacts.contacts = names.map((n, i) => ({
                    id: i + 1,
                    name: n,
                    phone: "+1 212 555 01" + (10 + i),
                    email: "",
                    favorite: n === "Dad"
                }));
    }

    function makeApp() {
        const app = createTemporaryObject(contactsApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && app.pageStack.currentPage.objectName === "contactsPage" && !app.pageStack.busy);
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(350);
        grabImage(app).save(shots + "/" + name + ".png");
    }

    function onPage(app, name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && !app.pageStack.busy);
        return app.pageStack.currentPage;
    }

    function test_alphabetical() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const sections = page.rows.map(r => r.section);
        compare(sections[0], "A");
        compare(sections[sections.length - 1], "#");
        compare(page.rows.find(r => r.section === "E").contact.name, "Émile Roux");
        shot(app, "contacts");
    }

    function test_aPersonsOwnRingtone() {
        const app = makeApp();
        const ada = Contacts.contacts[1];
        app.desk.openPerson(ada);
        const person = onPage(app, "personPage");
        keyClick("r");
        const page = onPage(app, "ringPage");
        const list = findChild(page, "rows");
        // One SIM: a ringtone and a vibration, and no more.
        compare(list.rows.map(r => r.id), ["tone0", "vibration0"]);
        compare(list.rows[0].value, "As other calls");
        tryVerify(() => list.activeFocus);
        keyClick(Qt.Key_Return);
        tryCompare(list, "opened", "tone0");
        shot(app, "contacts-ringtone");
        tryCompare(list, "currentIndex", 1);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        tryCompare(list, "opened", "");
        compare(Telephony.ringRules, [
            {
                group: "person",
                numbers: [ada.phone],
                slot: 0,
                tone: "file:///Tempo",
                vibration: ""
            }
        ]);
        verify(Telephony.log.includes("preview:file:///Tempo:"));
        list.rows[1].choices.find(c => c.name === "Double").act();
        compare(list.rows[1].value, "Double");
        app.pageStack.pop();
        tryVerify(() => app.pageStack.currentPage === person && !app.pageStack.busy);
        compare(Telephony.log[Telephony.log.length - 1], "preview::");
        compare(app.desk.rings.summary("person", [ada.phone]), "Tempo, vibration: Double");
        shot(app, "contacts-person-ringtone");
        app.desk.page("RingsPage.qml");
        const all = onPage(app, "ringsPage");
        compare(all.people.map(p => p.contact.name), ["Ada Lovelace"]);
        shot(app, "contacts-ringtones");
    }

    function test_stripGoesToALetter() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const strip = findChild(page, "strip");
        const list = findChild(page, "people");
        tryVerify(() => strip.visible);
        const at = letter => (strip.letters.indexOf(letter) + 0.5) * strip.height / 27;
        mousePress(strip, strip.width / 2, at("M"));
        compare(strip.touched, "M");
        compare(page.rows[list.currentIndex].contact.name, "Mei Chen");
        verify(list.contentY > 0);
        verify(findChild(strip, "bubble").visible);
        shot(app, "contacts-strip");
        // Nobody under Q: the next letter with someone.
        mouseMove(strip, strip.width / 2, at("Q"));
        compare(page.rows[list.currentIndex].contact.name, "Sam Okafor");
        mouseMove(strip, strip.width / 2, strip.height + 40);
        compare(page.rows[list.currentIndex].contact.name, "3 Guys Pizza");
        mouseRelease(strip, strip.width / 2, strip.height - 1);
        compare(strip.touched, "");
    }

    function test_typingSearches() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick("c");
        keyClick("h");
        compare(page.rows.map(r => r.contact.name), ["Ben Cho", "Mei Chen", "Morgan Chen"]);
        verify(!findChild(page, "strip").visible);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(onPage(app, "personPage").contact.name, "Mei Chen");
    }

    function test_initialsAndNumbersMatch() {
        const list = Contacts.contacts;
        const found = q => People.bookRows(list, q, false).map(r => r.contact.name);
        compare(found("gh"), ["Grace Hopper"]);
        compare(found("mor ch"), ["Morgan Chen"]);
        compare(found("5550117"), ["Dad"]);
        compare(found("xyz"), []);
    }

    function test_personIsCalledTextedStarredAndBlocked() {
        const app = makeApp();
        app.desk.openPerson(Contacts.contacts[1]);
        const page = onPage(app, "personPage");
        page.forceActiveFocus();
        shot(app, "contacts-person");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(Navigation.launches[0].appId, "phone");
        compare(JSON.parse(Navigation.launches[0].params).number, "+1 212 555 0111");
        keyClick("t");
        compare(Navigation.launches[1].appId, "messages");
        compare(JSON.parse(Navigation.launches[1].params).name, "Ada Lovelace");
        keyClick("f");
        verify(page.contact.favorite);
        keyClick("b");
        verify(page.blocked);
        verify(app.desk.rules.isBlocked("2125550111"));
        keyClick("b");
        verify(!page.blocked);
    }

    function test_newContactByKeyboard() {
        const app = makeApp();
        keyClick("n", Qt.ControlModifier);
        const page = onPage(app, "personEditor");
        const name = findChild(page, "nameField");
        tryVerify(() => name.activeFocus);
        page.save();
        compare(app.pageStack.currentPage, page);
        for (const c of "Kim")
            keyClick(c);
        keyClick(Qt.Key_Return);
        // The letters' printed digits: 5 6 1.
        for (const c of "dfw")
            keyClick(c);
        compare(page.lines.filter(l => l.kind === "phone").map(l => l.value), ["561", ""]);
        waitForRendering(app);
        mouseClick(findChild(page, "phoneKind"));
        shot(app, "contacts-new");
        for (let i = 0; i < 4; ++i)
            keyClick(Qt.Key_Return);
        onPage(app, "contactsPage");
        const kim = Contacts.contacts[Contacts.contacts.length - 1];
        compare(kim.name, "Kim");
        compare(kim.phones, [
            {
                type: "home",
                value: "561"
            }
        ]);
    }

    function test_editKeepsWhatIsNotChanged() {
        Contacts.contacts = [
            {
                id: 1,
                name: "Ada",
                phone: "111 222 3333",
                phones: [
                    {
                        type: "mobile",
                        value: "111 222 3333"
                    },
                    {
                        type: "fax",
                        value: "111 222 4444"
                    }
                ],
                emails: [
                    {
                        type: "work",
                        value: "ada@example.com"
                    }
                ],
                note: "Engines",
                favorite: true
            }
        ];
        const app = makeApp();
        app.desk.edit(Contacts.contacts[0]);
        const page = onPage(app, "personEditor");
        const name = findChild(page, "nameField");
        tryVerify(() => name.activeFocus);
        name.cursorPosition = name.length;
        keyClick("m");
        page.save();
        const ada = Contacts.contacts[0];
        compare(ada.name, "Adam");
        compare(ada.phones.map(p => p.type), ["mobile", "fax"]);
        compare(ada.emails[0].value, "ada@example.com");
        compare(ada.note, "Engines");
        verify(ada.favorite);
    }

    function test_favourites() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_Right);
        compare(page.rows.map(r => r.contact.name), ["Dad"]);
        keyClick(Qt.Key_Left);
        compare(page.rows.length, names.length);
    }

    function test_withoutPermissionItSaysSo() {
        Permissions.granted = false;
        const app = makeApp();
        compare(Permissions.requests, ["contacts"]);
        compare(app.pageStack.currentPage.rows.length, 0);
    }

    property var files: [
        {
            path: "/home/user/Downloads/contacts.vcf",
            name: "contacts.vcf",
            folder: "Downloads",
            people: 6
        },
        {
            path: "/home/user/Documents/Old phone.vcf",
            name: "Old phone.vcf",
            folder: "Documents",
            people: 143
        }
    ]
    property var inFile: []

    function person(name, phones, emails) {
        return {
            name: name,
            phones: (phones || []).map(p => ({
                        type: "mobile",
                        value: p
                    })),
            emails: (emails || []).map(e => ({
                        type: "home",
                        value: e
                    })),
            organization: "",
            note: ""
        };
    }

    function test_namesByLastName_data() {
        return [
            {
                tag: "plain",
                name: "Maya Chen",
                shown: "Chen, Maya"
            },
            {
                tag: "particle",
                name: "Vincent van Gogh",
                shown: "van Gogh, Vincent"
            },
            {
                tag: "suffix",
                name: "Martin King, Jr.",
                shown: "King, Martin Jr."
            },
            {
                tag: "one word",
                name: "Dad",
                shown: "Dad"
            },
            {
                tag: "no person",
                name: "Book club",
                shown: "Book club"
            },
            {
                tag: "digits",
                name: "3 Guys Pizza",
                shown: "3 Guys Pizza"
            },
            {
                tag: "company",
                name: "Acme, Inc.",
                shown: "Acme, Inc."
            },
            {
                tag: "already",
                name: "Rivera, Sam",
                shown: "Rivera, Sam"
            }
        ];
    }
    function test_namesByLastName(data) {
        compare(People.orderedName(data.name, true), data.shown);
    }

    function test_listByLastName() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        keyClick(Qt.Key_Menu);
        tryVerify(() => page.menu.open);
        page.menu.pick(page.menu.items.findIndex(i => i.name === "List by last name"));
        compare(page.rows[0].name, "Aziz, Farah");
        compare(page.rows.find(r => r.contact.name === "Émile Roux").section, "R");
        shot(app, "contacts-last");
        app.desk.setByLast(false);
        compare(page.rows[0].name, "Ada Lovelace");
    }

    function test_importTellsNewFromKnown() {
        const plan = Merge.importPlan([person("Maya Lopez", ["555 010 0200"]), person("maya LOPEZ", [], ["maya@example.com"]), person("Tom Weller", ["(212) 555-0128"]), person("Weller, Tom", ["+1 646 555 0999"]), person("Sam", ["2125550127"]), person("Dad", ["+44 20 7946 0000"]), person("Hal Finney", ["+12125550121"])], Contacts.contacts);
        compare(plan.map(p => p.kind + " " + p.name + " " + p.added), ["new Dad 1", "new Maya Lopez 2", "more Tom Weller 1", "known Hal Finney 0", "known Sam Okafor 0"]);
        // The contact keeps its name and gets the number.
        compare(plan[2].data.name, "Tom Weller");
        compare(plan[2].data.phones.length, 2);
    }

    function test_importSaves() {
        inFile = [person("Maya Lopez", ["555 010 0200"], ["maya@example.com"]), person("Noah Patel", ["555 010 0300"]), person("Olivia Grant", ["555 010 0301"]), person("Tom Weller", ["+1 646 555 0999"]), person("Hal Finney", ["+12125550121"])];
        const app = makeApp();
        app.pageStack.currentPage.mainMenu();
        const menu = app.pageStack.currentPage.menu;
        shot(app, "contacts-menu");
        menu.pick(menu.items.findIndex(i => i.name === "Import from a file"));
        const page = onPage(app, "importPage");
        page.forceActiveFocus();
        shot(app, "import-files");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(page.count, 4);
        shot(app, "import-people");
        // Not the first one.
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Space);
        compare(page.count, 3);
        const before = Contacts.contacts.length;
        keyClick("i");
        onPage(app, "contactsPage");
        compare(Contacts.contacts.length, before + 2);
        verify(!Contacts.contacts.some(c => c.name === "Maya Lopez"));
        compare(Contacts.contacts.find(c => c.name === "Tom Weller").phones.length, 2);
    }

    // The address book is read after the app has started for a share.
    function test_importWaitsForTheAddressBook() {
        const all = Contacts.contacts;
        Contacts.contacts = [];
        inFile = [person("Hal Finney", ["+12125550121"])];
        const app = makeApp();
        app.receiveShare([
            {
                filePath: "/home/user/.cache/marathon-apps/contacts/x/one.vcf"
            }
        ]);
        const page = onPage(app, "importPage");
        compare(page.count, 1);
        Contacts.contacts = all;
        compare(page.count, 0);
        compare(page.plan[0].kind, "known");
    }

    function test_aBrokenFileSaysSo() {
        const app = makeApp();
        app.desk.page("ImportPage.qml", {
            path: "/broken.vcf"
        });
        const page = onPage(app, "importPage");
        compare(findChild(page, "empty").title, "This file could not be read");
    }

    function test_duplicatesAreFound() {
        const list = [person("Maya Chen", ["+1 415 555 0142"]), person("Chen, Maya", [], ["maya@example.com"]), person("Maya", ["(415) 555-0142"]), person("Dad", ["2125550117"]), person("Mum", ["212 555 0117"]), person("Alex", ["6465550100"]), person("Alex", ["6465550101"]), person("Bank", ["55555"]), person("Taxi", ["55555"])].map((p, i) => Object.assign(p, {
                id: i + 1,
                favorite: i === 2
            }));
        const found = Merge.duplicates(list);
        compare(found.map(g => g.sure + " " + g.people.map(p => p.id).sort().join()), ["true 1,2,3", "false 6,7", "false 4,5"]);
        // The favourite stays, with the longer name, the number written in
        // full and the address.
        compare(found[0].people[0].id, 3);
        compare(found[0].data.name, "Maya Chen");
        compare(found[0].data.phones.map(e => e.value), ["+1 415 555 0142"]);
        compare(found[0].data.emails.length, 1);
        verify(found[0].data.favorite);
        compare(found[2].data.note, "Also: Mum");
    }

    function test_duplicatesAreMerged() {
        const app = makeApp();
        Contacts.contacts = Contacts.contacts.concat([
            {
                id: 50,
                name: "Ada Lovelace",
                phone: "+1 646 555 0142",
                email: "ada@example.com",
                favorite: false
            },
            {
                id: 51,
                name: "Mei Chen",
                phone: "(212) 555-0123",
                email: "",
                favorite: false
            },
            {
                id: 52,
                name: "Mum",
                phone: "+12125550117",
                email: "",
                favorite: false
            }
        ]);
        const before = Contacts.contacts.length;
        app.desk.page("MergePage.qml");
        const page = onPage(app, "mergePage");
        page.forceActiveFocus();
        compare(page.groups.length, 3);
        compare(page.count, 2);
        shot(app, "merge");
        keyClick("m");
        tryVerify(() => page.menu.open);
        shot(app, "merge-ask");
        compare(Contacts.contacts.length, before);
        keyClick(Qt.Key_Return);
        tryCompare(page, "count", 0);
        compare(Contacts.contacts.length, before - 2);
        const ada = Contacts.contacts.filter(c => c.name === "Ada Lovelace");
        compare(ada.length, 1);
        compare(ada[0].phones.length, 2);
        // Dad and Mum share a phone and stay two.
        compare(page.groups.length, 1);
        verify(!page.groups[0].sure);
    }
}
