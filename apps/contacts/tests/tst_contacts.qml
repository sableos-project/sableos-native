import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "../sable"
import "../sable/People.js" as People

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
        }
    }

    readonly property var names: ["Zoe Quinn", "Ada Lovelace", "Alex Rivera", "Ana Ortiz", "Ben Cho", "Book club", "Carla Mendes", "Dad", "Émile Roux", "Farah Aziz", "Grace Hopper", "Hal Finney", "Jamie Lee", "Mei Chen", "Morgan Chen", "Nadia Farouk", "Priya Nair", "Sam Okafor", "Tom Weller", "3 Guys Pizza"]

    function init() {
        Contacts.reset();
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
}
