import QtQuick
import QtTest
import Sailfish.Silica 1.0
import MarathonOS.Services
import ".."
import "../sable/Mail.js" as Mail

// SableOS's Mail at the Zinwa Q25's app size.
TestCase {
    id: suite

    name: "SableMail"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    Component {
        id: value
        QtObject {
            property var value: ""
        }
    }
    Component {
        id: emailApp
        EmailApp {
            width: 720
            height: 604
        }
    }

    function init() {
        MailService.reset();
    }

    function mail() {
        MailService.setAccount("Personal");
        MailService.currentFolderName = "Inbox";
        MailService.accountList = [
            {
                id: "1",
                name: "Personal",
                address: "me@example.com",
                folders: [
                    {
                        id: "10",
                        name: "Inbox",
                        kind: "inbox",
                        unread: 2,
                        count: 5
                    },
                    {
                        id: "11",
                        name: "Drafts",
                        kind: "drafts",
                        unread: 0,
                        count: 1
                    },
                    {
                        id: "12",
                        name: "Sent",
                        kind: "sent",
                        unread: 0,
                        count: 9
                    },
                    {
                        id: "13",
                        name: "Archive",
                        kind: "archive",
                        unread: 0,
                        count: 9
                    },
                    {
                        id: "14",
                        name: "Trash",
                        kind: "trash",
                        unread: 0,
                        count: 0
                    }
                ]
            }
        ];
        MailService.addMessage("1", "Maya Chen", "Dinner on Friday", true);
        MailService.addMessage("2", "Sam Okafor", "The plans for the new kitchen", true, {
            hasAttachment: true
        });
        MailService.addMessage("3", "City Library", "Your books are due on Monday", false, {
            timestamp: "Tue"
        });
        MailService.addMessage("4", "Dana Ruiz", "Photos from the lake", false, {
            timestamp: "Mon"
        });
        MailService.addMessage("5", "Transit Alerts", "Line 4 runs late this weekend", false, {
            timestamp: "12 Dec"
        });
        const body = (from, subject, extra) => Object.assign({
                from: from,
                to: ["me@example.com", "Dana Ruiz <dana@example.com>"],
                cc: ["Lee <lee@example.com>"],
                subject: subject,
                date: new Date(2026, 11, 23, 9, 30),
                bodyPlain: "Hello,\n\nThe table is booked for seven. Bring the drawings if you have them, so that we can go over them before the others come.\n\nMaya",
                bodyHtml: "",
                attachments: []
            }, extra || {});
        MailService.bodies = {
            "1": body("Maya Chen <maya@example.com>", "Dinner on Friday"),
            "2": body("Sam Okafor <sam@example.com>", "The plans for the new kitchen", {
                attachments: [
                    {
                        name: "Kitchen plans.pdf",
                        mime: "application/pdf",
                        size: 2411724,
                        location: "2"
                    },
                    {
                        name: "Wall.jpg",
                        mime: "image/jpeg",
                        size: 811724,
                        location: "3"
                    }
                ]
            }),
            "3": body("City Library <library@example.com>", "Your books are due on Monday")
        };
    }

    function start() {
        const app = createTemporaryObject(emailApp, suite, {
            draftStore: createTemporaryObject(value, suite),
            legacyDraft: createTemporaryObject(value, suite)
        });
        tryVerify(() => app.pageStack.currentPage !== null && !app.pageStack.busy);
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function shown(app, name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && !app.pageStack.busy, 5000, name);
        wait(20);
        return app.pageStack.currentPage;
    }

    function shot(app, name) {
        if (shots === "")
            return;
        wait(300);
        const image = grabImage(app);
        image.save(shots + "/mail-" + name + ".png");
    }

    function type(text) {
        for (const c of text)
            keyClick(c);
    }

    function test_theKeysOfTheInbox() {
        mail();
        const app = start();
        const page = shown(app, "inboxPage");
        const list = findChild(page, "messageView");
        tryCompare(list, "count", 5);
        shot(app, "inbox");
        keyClick(Qt.Key_Down);
        compare(list.currentItem.messageId, "1");
        keyClick(Qt.Key_Z);
        compare(MailService.called("markAsRead")[0].args, ["1", true]);
        keyClick(Qt.Key_J);
        compare(list.currentItem.messageId, "2");
        keyClick(Qt.Key_K);
        compare(list.currentItem.messageId, "1");
        keyClick(Qt.Key_B);
        compare(list.currentItem.messageId, "5");
        keyClick(Qt.Key_T);
        compare(list.currentItem.messageId, "1");
        keyClick(Qt.Key_Menu);
        verify(page.menu.open);
        shot(app, "menu");
        keyClick(Qt.Key_Escape);
        tryVerify(() => !page.menu.open);
        const checks = MailService.called("refresh").length;
        keyClick(Qt.Key_H);
        compare(MailService.called("refresh").length, checks + 1);
    }

    function test_deletingCanBeTakenBackAndArchivingWaits() {
        mail();
        const app = start();
        const page = shown(app, "inboxPage");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_D);
        compare(app.pendingMoveId, "1");
        compare(MailService.called("moveToTrash").length, 0);
        findChild(page, "remorse").cancel();
        compare(app.pendingMoveId, "");
        keyClick(Qt.Key_V);
        compare(app.pendingMoveKind, "archive");
        app.commitPendingMove();
        compare(MailService.called("moveToArchive").length, 1);
    }

    function test_searchFinds() {
        mail();
        const app = start();
        const page = shown(app, "inboxPage");
        keyClick(Qt.Key_S);
        type("lake");
        tryCompare(findChild(page, "messageView"), "count", 1);
        keyClick(Qt.Key_Return);
        compare(findChild(page, "messageView").currentItem.messageId, "4");
    }

    function test_readingAndAnswering() {
        mail();
        const app = start();
        shown(app, "inboxPage");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        let page = shown(app, "messagePage");
        compare(findChild(page, "sender").text, "Sam Okafor");
        compare(findChild(page, "addressees").text, "to you and 2 others");
        shot(app, "message");
        keyClick(Qt.Key_A);
        compare(MailService.called("saveAttachment")[0].args, ["2", "2"]);
        keyClick(Qt.Key_K);
        compare(page.messageId, "1");
        keyClick(Qt.Key_L);
        page = shown(app, "composePage");
        compare(page.to.recipients, ["Maya Chen <maya@example.com>", "Dana Ruiz <dana@example.com>"]);
        compare(page.cc.recipients, ["Lee <lee@example.com>"]);
        compare(page.fields.subject, "Re: Dinner on Friday");
        type("Yes");
        verify(page.fields.body.startsWith("Yes\n\n"));
        shot(app, "compose");
        keyClick(Qt.Key_Return, Qt.AltModifier);
        compare(MailService.called("send").length, 0);
        mouseClick(findChild(page, "action-send"));
        const sent = MailService.called("send")[0].args;
        compare(sent[0], "Maya Chen <maya@example.com>, Dana Ruiz <dana@example.com>");
        compare(app.drafts.length, 0);
        shown(app, "messagePage");
        keyClick(Qt.Key_Backspace);
        shown(app, "inboxPage");
        compare(app.pendingMoveId, "1");
        app.commitPendingMove();
        compare(MailService.called("moveToTrash")[0].args, ["1"]);
    }

    function test_backKeepsADraftAndDThrowsItAway() {
        mail();
        const app = start();
        shown(app, "inboxPage");
        keyClick(Qt.Key_C);
        const page = shown(app, "composePage");
        const to = findChild(page, "toField");
        const subject = findChild(page, "subjectField");
        const body = findChild(page, "body");
        type("nobody");
        verify(to.activeFocus);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Up);
        verify(to.activeFocus);
        compare(to.text, "nobody");
        // Only an intentional tap (or Tab) changes the active editor.
        mouseClick(subject, subject.width / 2, subject.height / 2);
        tryVerify(() => subject.activeFocus);
        verify(to.bad);
        type("Hi");
        keyClick(Qt.Key_Return);
        verify(subject.activeFocus);
        compare(subject.text, "Hi");
        mouseClick(body, 20, 20);
        tryVerify(() => body.activeFocus);
        type("Draft");
        keyClick(Qt.Key_Up);
        verify(body.activeFocus);
        compare(page.fields.body, "Draft");
        mouseClick(subject, subject.width / 2, subject.height / 2);
        tryVerify(() => subject.activeFocus);
        page.send();
        compare(MailService.called("send").length, 0);
        app.pageStack.pop();
        shown(app, "inboxPage");
        tryCompare(app.drafts, "length", 1);
        compare(app.drafts[0].subject, "Hi");
        compare(app.drafts[0].body, "Draft");
        app.compose({
            draftKey: "new-1",
            defaultSubject: "Second"
        });
        shown(app, "composePage").persistDraft();
        app.pageStack.pop();
        shown(app, "inboxPage");
        app.continueDraft();
        shown(app, "draftsPage");
        shot(app, "drafts");
        keyClick(Qt.Key_D);
        compare(app.drafts.length, 1);
    }

    function test_theMenuKeepsADraft() {
        mail();
        const app = start();
        shown(app, "inboxPage");
        app.compose({
            defaultSubject: "Later"
        });
        const page = shown(app, "composePage");
        page.showMenu();
        const menu = findChild(page, "menuList");
        const row = menu.model.findIndex(item => item.name === "Keep as a draft");
        menu.model[row].act();
        shown(app, "inboxPage");
        compare(app.drafts[0].subject, "Later");
    }

    function test_foldersOpen() {
        mail();
        const app = start();
        shown(app, "inboxPage");
        keyClick(Qt.Key_Q);
        shown(app, "foldersPage");
        shot(app, "folders");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        shown(app, "inboxPage");
        compare(MailService.currentFolderId, "12");
    }

    function test_aPopAccount() {
        const app = start();
        shown(app, "inboxPage");
        shot(app, "none");
        keyClick(Qt.Key_Return);
        const add = shown(app, "addAccountPage");
        shot(app, "add");
        add.choose("other");
        const page = shown(app, "signInPage");
        verify(!page.showServers);
        type("me@post.example");
        keyClick(Qt.Key_Return);
        compare(MailService.called("findServers").length, 1);
        verify(page.showServers, "nobody lists them");
        type("secret");
        page.setPop(true);
        compare(findChild(page, "incomingHost").text, "pop.post.example");
        compare(findChild(page, "incomingPort").text, "995");
        page.deletes = true;
        shot(app, "pop");
        page.submit();
        compare(MailService.called("addImapAccount")[0].args, ["me@post.example", "me@post.example", "pop.post.example", 995, 21, "smtp.post.example", 465, 1, "me@post.example", "secret"]);
        verify(page.busy);
        MailService.accountSetupFailed("login");
        verify(findChild(page, "problem").text !== "");
        page.submit();
        MailService.accountSetupSucceeded("1");
        shown(app, "inboxPage");
    }

    function test_gmailKnowsItsServers() {
        const app = start();
        app.addAccount();
        const add = shown(app, "addAccountPage");
        add.choose("gmail");
        const page = shown(app, "signInPage");
        type("me@gmail.com");
        keyClick(Qt.Key_Return);
        verify(findChild(page, "passwordField").activeFocus);
        type("abcd efgh");
        shot(app, "gmail");
        page.submit();
        compare(MailService.called("addImapAccount").length, 0);
        type(" ijkl mnop");
        page.submit();
        const args = MailService.called("addImapAccount")[0].args;
        compare(args.slice(2, 5), ["imap.gmail.com", 993, 1]);
        compare(args[9], "abcdefghijklmnop");
        compare(MailService.called("findServers").length, 0);
    }

    function test_setupTypingDoesNotNavigate() {
        const app = start();
        app.addAccount();
        const add = shown(app, "addAccountPage");
        const address = findChild(add, "address");
        address.forceActiveFocus();
        type("me");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Up);
        verify(address.activeFocus);
        keyClick(Qt.Key_End);
        type("@gmail.com");
        compare(address.text, "me@gmail.com");
        compare(app.pageStack.currentPage, add);
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        const password = findChild(page, "passwordField");
        tryVerify(() => password.activeFocus);
        type("abcd");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Up);
        keyClick(Qt.Key_Return, Qt.AltModifier);
        verify(password.activeFocus);
        keyClick(Qt.Key_End);
        type("efgh");
        compare(password.text, "abcdefgh");
        compare(app.pageStack.currentPage, page);
        compare(MailService.called("addImapAccount").length, 0);
        verify(!findChild(page, "help").keyboardActivation);
    }

    function test_passwordVisibilityRetainsFocusAndPrivacy() {
        const app = start();
        app.addAccount();
        shown(app, "addAccountPage");
        type("me@gmail.com");
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        const field = findChild(page, "passwordField");
        const toggle = findChild(field, "passwordVisibilityToggle");
        tryVerify(() => field.activeFocus);
        verify(toggle.visible);
        compare(field.input.echoMode, TextInput.Password);
        type("abcd efgh");
        field.input.cursorPosition = 3;
        mouseClick(toggle);
        compare(field.input.echoMode, TextInput.Normal);
        compare(field.input.displayText, "abcd efgh");
        compare(field.input.cursorPosition, 3);
        verify(field.activeFocus);
        verify(field.input.inputMethodHints & Qt.ImhSensitiveData);
        verify(field.input.inputMethodHints & Qt.ImhNoPredictiveText);
        verify(field.input.inputMethodHints & Qt.ImhNoAutoUppercase);
        mouseClick(toggle);
        compare(field.input.echoMode, TextInput.Password);
        compare(field.text, "abcd efgh");
        verify(field.activeFocus);
        mouseClick(toggle);
        compare(field.input.echoMode, TextInput.Normal);
        findChild(page, "nameField").forceActiveFocus();
        tryCompare(field.input, "echoMode", TextInput.Password);
        compare(field.text, "abcd efgh");
        compare(MailService.called("addImapAccount").length, 0);
    }

    function test_theAddressIsEnough() {
        const app = start();
        MailService.servers = {
            "me@isp.example": "later"
        };
        app.addAccount();
        const add = shown(app, "addAccountPage");
        type("me");
        keyClick(Qt.Key_Return);
        verify(findChild(add, "problem").text !== "");
        type("@isp.example");
        shot(app, "address");
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        tryVerify(() => findChild(page, "passwordField").activeFocus);
        compare(MailService.called("findServers")[0].args, ["me@isp.example"]);
        type("secret");
        page.submit();
        compare(MailService.called("addImapAccount").length, 0, "waits for the servers");
        verify(page.waiting);
        MailService.serversFound("me@isp.example", {
            host: "in.isp.example",
            port: 995,
            security: 11,
            smtpHost: "out.isp.example",
            smtpPort: 587,
            smtpSecurity: 2,
            username: "me"
        });
        compare(MailService.called("addImapAccount")[0].args, ["me@isp.example", "me@isp.example", "in.isp.example", 995, 11, "out.isp.example", 587, 2, "me", "secret"]);
        verify(!page.showServers);
        MailService.accountSetupFailed("login");
        verify(page.showServers, "to check them");
        shot(app, "found");
    }

    function test_aCompanyAtGoogle() {
        const app = start();
        MailService.servers = {
            "me@firm.example": {
                host: "imap.gmail.com",
                port: 993,
                security: 1,
                smtpHost: "smtp.gmail.com",
                smtpPort: 465,
                smtpSecurity: 1,
                username: "me@firm.example"
            }
        };
        app.addAccount();
        shown(app, "addAccountPage");
        type("me@firm.example");
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        compare(page.provider, "gmail");
        verify(findChild(page, "help").visible);
        shot(app, "firm");
        type("abcdefghijklmnop");
        page.submit();
        compare(MailService.called("addImapAccount")[0].args.slice(1, 4), ["me@firm.example", "imap.gmail.com", 993]);
    }

    function test_typedServersStay() {
        const app = start();
        MailService.servers = {
            "me@isp.example": "later"
        };
        app.addAccount();
        shown(app, "addAccountPage");
        type("me@isp.example");
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        findChild(page, "incomingHost").text = "mine.isp.example";
        MailService.serversFound("me@other.example", {});
        verify(page.finding !== "");
        MailService.serversFound("me@isp.example", {
            host: "in.isp.example"
        });
        compare(findChild(page, "incomingHost").text, "mine.isp.example");
        verify(page.showServers);
    }

    function test_wordsForPeople() {
        compare(Mail.person("\"Chen, Maya\" <maya@example.com>"), {
            name: "Chen, Maya",
            address: "maya@example.com"
        });
        compare(Mail.initials("Maya Chen"), "MC");
        compare(Mail.initials("maya@example.com"), "M");
        compare(Mail.addressees({
            to: ["Me@example.com"]
        }, "me@example.com"), "to you");
        const own = Mail.replyAll({
            from: "me@example.com",
            to: ["a@example.com", "b@example.com"],
            subject: "x"
        }, "", "me@example.com");
        compare(own.defaultTo, "a@example.com, b@example.com");
    }
}
