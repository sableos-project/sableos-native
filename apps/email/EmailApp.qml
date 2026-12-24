pragma ComponentBehavior: Bound
import QtQuick
import QtQml.Models
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Services
import Nemo.Configuration 1.0
import Sailfish.Share 1.0
import "MailLogic.js" as Logic
import "pages"
import "cover"
import "sable"
import "sable/Mail.js" as Mail

ApplicationWindow {
    id: app

    // SableOS's pages (sable/).
    property bool sable: true
    property var mail: MailService
    property var draftStore: ConfigurationValue {
        key: "/apps/email/drafts"
        defaultValue: "{}"
    }
    property var legacyDraft: ConfigurationValue {
        key: "/apps/email/composeDraft"
        defaultValue: ""
    }
    readonly property var drafts: Logic.draftList(Logic.parseDrafts(draftStore ? draftStore.value : ""))
    // accounts is null when MailService couldn't reach QMailStore.
    readonly property bool serviceAvailable: mail.accounts !== null
    // rowCount() isn't notifiable; currentAccountId changes on account add/remove.
    readonly property bool hasAccount: serviceAvailable && mail.currentAccountId !== "" && mail.accounts.rowCount() > 0
    readonly property int unreadCount: hasAccount ? mail.unreadCount : 0
    property string latestSender: ""
    property string latestSubject: ""
    // A message moved from its own page waits out the inbox's remorse.
    property string pendingMoveId: ""
    property string pendingMoveKind: ""
    // Kind of the open folder (inbox, sent, outbox…) for its empty state.
    property string folderKind: "inbox"
    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""

    function commitPendingMove() {
        if (pendingMoveId === "")
            return;
        const id = pendingMoveId;
        const kind = pendingMoveKind;
        pendingMoveId = "";
        pendingMoveKind = "";
        move(id, kind);
    }

    function cancelPendingMove() {
        pendingMoveId = "";
        pendingMoveKind = "";
    }

    function move(id, kind) {
        if (kind === "archive" ? mail.moveToArchive(id) : mail.moveToTrash(id))
            return true;
        Notices.show(kind === "archive" ? qsTr("No Archive folder on this account") : qsTr("Couldn't delete the message. Try again."));
        return false;
    }

    function requestMove(id, kind) {
        commitPendingMove();
        pendingMoveId = id;
        pendingMoveKind = kind;
        const inbox = showInbox();
        inbox.remorseMove(kind);
    }

    function showInbox() {
        const inbox = pageStack.find(p => p.objectName === "inboxPage");
        if (pageStack.currentPage !== inbox)
            pageStack.pop(inbox);
        return inbox;
    }

    function compose(properties) {
        return pageStack.push(Qt.resolvedUrl(sable ? "sable/ComposePage.qml" : "pages/MailComposePage.qml"), Object.assign({
            mail: mail,
            draftStore: draftStore,
            draftKey: "new-" + Date.now()
        }, properties || {}));
    }

    // From the share sheet: a new message with the shared files attached and
    // any text as its body.
    function receiveShare(resources) {
        const files = resources.filter(r => r.filePath).map(r => r.filePath);
        const body = resources.filter(r => !r.filePath && r.data).map(r => r.name && r.name !== r.data ? r.name + "\n" + r.data : r.data).join("\n\n");
        activate();
        return compose({
            attachments: files,
            defaultBody: body
        });
    }

    function continueDraft() {
        if (drafts.length === 1)
            return compose({
                draftKey: drafts[0].key
            });
        return pageStack.push(Qt.resolvedUrl(sable ? "sable/DraftsPage.qml" : "pages/DraftsPage.qml"), {
            app: app
        });
    }

    function deleteDraft(key) {
        draftStore.value = Logic.withDraft(draftStore.value, key, {
            to: "",
            cc: "",
            bcc: "",
            subject: "",
            body: ""
        }, 0);
    }

    function openFolder(accountId, folderId, kind) {
        mail.currentAccountId = accountId;
        mail.currentFolderId = folderId;
        folderKind = kind;
        showInbox();
        if (kind !== "outbox")
            mail.refresh();
    }

    function openMessage(id) {
        mail.markAsRead(id, true);
        return pageStack.push(Qt.resolvedUrl(sable ? "sable/MessagePage.qml" : "pages/MailMessagePage.qml"), {
            app: app,
            messageId: id
        });
    }

    // A notification's message, or "compose" with a to and a subject. A draft
    // being written is saved first.
    function openRoute(name, paramsJson) {
        if (name === "compose") {
            let given = {};
            try {
                given = JSON.parse(paramsJson || "{}");
            } catch (e) {}
            saveDraft();
            return compose({
                defaultTo: String(given.to || ""),
                defaultSubject: String(given.subject || "")
            });
        }
        if (name !== "message")
            return null;
        const ref = Logic.routedMessage(paramsJson);
        saveDraft();
        const id = ref ? mail.findMessage(ref.accountId, ref.folder, ref.uid, ref.validity) : "";
        if (id === "") {
            Notices.show(qsTr("That message is no longer here"));
            return null;
        }
        if (mail.currentAccountId !== ref.accountId)
            mail.currentAccountId = ref.accountId;
        showInbox();
        return openMessage(id);
    }

    function saveDraft() {
        const page = pageStack.currentPage;
        if (page && page.edited === true)
            page.persistDraft();
    }

    // The address mail of the open account comes to.
    readonly property string ownAddress: {
        const a = mail.accountList.find(x => String(x.id) === String(mail.currentAccountId));
        return a ? a.address || "" : "";
    }

    // Writes a "reply", "replyAll" or "forward" to a message. Each has a draft
    // of its own.
    function answer(id, how) {
        const message = mail.openMessage(id);
        if (!message.from && !message.subject)
            return Notices.show(qsTr("That message is no longer here"));
        const date = message.date ? Qt.formatDateTime(message.date, Qt.locale().dateTimeFormat(Locale.ShortFormat)) : "";
        const text = how === "forward" ? Logic.forwardPrefill(message, date) : how === "replyAll" ? Mail.replyAll(message, date, ownAddress) : Mail.reply(message, date);
        return compose(Object.assign({
            draftKey: how + "-" + id
        }, text));
    }

    function addAccount() {
        pageStack.push(Qt.resolvedUrl("sable/AddAccountPage.qml"), {
            app: app
        });
    }

    function openInbox() {
        const account = mail.accountList.find(a => String(a.id) === String(mail.currentAccountId));
        const inbox = account ? (account.folders || []).find(f => f.kind === "inbox") : null;
        if (inbox)
            openFolder(account.id, inbox.id, "inbox");
    }

    // The message `by` rows after one in the open folder, or "".
    function neighbour(id, by) {
        const rows = latest.items;
        for (let i = 0; i < rows.count; ++i)
            if (String(rows.get(i).model.messageId) === id)
                return i + by >= 0 && i + by < rows.count ? String(rows.get(i + by).model.messageId) : "";
        return "";
    }

    function updateLatest() {
        const top = hasAccount && latest.items.count > 0 ? latest.items.get(0).model : null;
        latestSender = top ? String(top.from || "") : "";
        latestSubject = top ? String(top.subject || "") : "";
    }

    appId: "email"
    onApplicationActiveChanged: {
        if (!applicationActive)
            saveDraft();
    }
    onHasAccountChanged: {
        if (hasAccount)
            Qt.callLater(mail.refresh);
        updateLatest();
    }
    Component.onCompleted: {
        const legacy = Logic.parseDrafts(legacyDraft.value);
        if (legacy.to !== undefined) {
            draftStore.value = Logic.withDraft(draftStore.value, "new-0", Object.assign({
                to: "",
                cc: "",
                bcc: "",
                subject: "",
                body: ""
            }, legacy), 0);
            legacyDraft.value = "";
        }
        if (hasAccount)
            Qt.callLater(mail.refresh);
        updateLatest();
        openRoute(route, routeParams);
    }
    Component.onDestruction: commitPendingMove()

    Connections {
        target: app.mail
        ignoreUnknownSignals: true
        function onSendSucceeded() {
            Notices.show(qsTr("Sent"));
        }
        function onSendFailed(reason) {
            Notices.show(Logic.sendFailureText(reason));
        }
        function onCurrentFolderChanged() {
            app.folderKind = "inbox";
        }
    }

    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId === app.appId) {
                app.activate();
                app.openRoute(route, JSON.stringify(params || {}));
            }
        }
    }

    DelegateModel {
        id: latest

        model: app.hasAccount ? app.mail.messages : null
        onModelChanged: Qt.callLater(app.updateLatest)
    }
    ShareProvider {
        method: "mail"
        capabilities: ["image/*", "application/pdf", "text/plain", "text/x-url"]
        onTriggered: resources => app.receiveShare(resources)
    }

    MailActions {
        app: app
        messages: latest.items
    }
    Connections {
        target: app.hasAccount ? app.mail.messages : null
        ignoreUnknownSignals: true
        function onDataChanged() {
            Qt.callLater(app.updateLatest);
        }
        function onModelReset() {
            Qt.callLater(app.updateLatest);
        }
        function onRowsInserted() {
            Qt.callLater(app.updateLatest);
        }
        function onRowsRemoved() {
            Qt.callLater(app.updateLatest);
        }
        function onLayoutChanged() {
            Qt.callLater(app.updateLatest);
        }
    }

    cover: Component {
        MailCover {
            available: app.hasAccount
            unread: app.unreadCount
            sender: app.latestSender
            subject: app.latestSubject
            onNewMessageRequested: {
                app.activate();
                app.compose();
            }
        }
    }

    initialPage: sable ? sableInbox : marathonInbox

    Component {
        id: sableInbox

        SableInboxPage {
            app: app
        }
    }
    Component {
        id: marathonInbox

        InboxPage {
            app: app
        }
    }
}
