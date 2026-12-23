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
        keyClick(Qt.Key_U);
        compare(MailService.called("markAsRead")[0].args, ["1", true]);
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
        keyClick(Qt.Key_E);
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
        keyClick(Qt.Key_O);
        compare(MailService.called("saveAttachment")[0].args, ["2", "2"]);
        keyClick(Qt.Key_P);
        compare(page.messageId, "1");
        keyClick(Qt.Key_L);
        page = shown(app, "composePage");
        compare(page.to.recipients, ["Maya Chen <maya@example.com>", "Dana Ruiz <dana@example.com>"]);
        compare(page.cc.recipients, ["Lee <lee@example.com>"]);
        compare(page.fields.subject, "Re: Dinner on Friday");
        type("Yes");
        verify(page.fields.body.startsWith("Yes\n\n"));
        shot(app, "compose");
        keyClick(Qt.Key_Return, Qt.ControlModifier);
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
        type("nobody");
        keyClick(Qt.Key_Down);
        verify(findChild(page, "subjectField").activeFocus);
        verify(findChild(page, "toField").bad);
        type("Hi");
        keyClick(Qt.Key_Return);
        verify(findChild(page, "body").activeFocus);
        keyClick(Qt.Key_Up);
        verify(findChild(page, "subjectField").activeFocus);
        page.send();
        compare(MailService.called("send").length, 0);
        app.pageStack.pop();
        shown(app, "inboxPage");
        tryCompare(app.drafts, "length", 1);
        compare(app.drafts[0].subject, "Hi");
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

    function test_foldersOpen() {
        mail();
        const app = start();
        shown(app, "inboxPage");
        keyClick(Qt.Key_V);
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
        shown(app, "addAccountPage");
        shot(app, "add");
        for (let i = 0; i < 5; ++i)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        type("me@post.example");
        keyClick(Qt.Key_Return);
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
        shown(app, "addAccountPage");
        keyClick(Qt.Key_Return);
        const page = shown(app, "signInPage");
        type("me@gmail.com");
        keyClick(Qt.Key_Down);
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
