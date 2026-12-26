pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import QtQml.Models
import Sailfish.Silica 1.0 as Silica
import "../core/Clock.js" as Clock

// The Hub: every message, mail, call and notification in one flat list, with
// the accounts on the left, a row's actions on the right and an action bar.
// Lies over Marathon's MarathonHub, which hosts it and keeps the interface to
// the shell.
Rectangle {
    id: root

    objectName: "sableHub"

    // The MarathonHub around this.
    required property var hub
    readonly property bool peeking: hub.isInPeekMode

    // "", "priority", "unread" or "mail"; an account is hub.filterApp.
    property string view: ""
    property bool accountsOpen: false
    // What the panel on the right shows: { title, items: [{ icon, label, key, run, last }] }.
    property var menu: null
    property bool menuOpen: false
    property bool selecting: false
    property var selected: []
    // The notification being answered.
    property var replyTo: null

    // The trackpad's row, -1 for none.
    property int pointed: -1

    readonly property real accountsWidth: SableLook.dp(264)
    readonly property real menuWidth: SableLook.dp(236)
    // The trackpad's account, -1 for none; past the last is the settings row.
    property int pointedAccount: -1

    // While one is open the pages stay put.
    readonly property bool overlayOpen: accountsOpen || menuOpen

    readonly property var mailApps: ["email", "mail"]
    readonly property int unreadCount: hub.sources.reduce((sum, s) => sum + s.unread, 0)
    readonly property int priorityCount: {
        const senders = SableLook.prioritySenders;
        return NotificationService.notifications.filter(n => !n.read && senders.indexOf(SableLook.senderKey(n.appId, n.title)) >= 0).length;
    }
    // With senders grouped, the notifications of each by the newest's id: that
    // one has the row, and stands for the others the list would show.
    readonly property var threads: {
        const newest = {}, all = {};
        if (!SableLook.groupsSenders)
            return all;
        const said = NotificationService.notifications.filter(n => !n.ongoing && passes(n.appId, n.title, n.read));
        said.sort((a, b) => b.timestamp - a.timestamp || b.id - a.id);
        for (const n of said) {
            const who = senderOf(n);
            if (who === "")
                continue;
            const first = newest[who] ?? (newest[who] = n.id);
            all[first] = (all[first] ?? []).concat([n]);
        }
        return all;
    }
    readonly property var folded: Object.values(threads).reduce((all, thread) => all.concat(thread.slice(1).map(n => n.id)), [])
    onFoldedChanged: Qt.callLater(shownFilter.invalidate)
    readonly property string heading: {
        if (selecting)
            return qsTr("%n selected", "", selected.length);
        if (hub.filterApp !== "")
            return hub.accountFor(hub.filterApp);
        return qsTr("Hub");
    }

    // The accounts: everything, Priority, the ones everybody has, then every
    // other app in the list.
    readonly property var accounts: {
        const always = ["messages", "email", "phone"];
        const row = (app, label) => ({
                    "app": app,
                    "view": "",
                    "icon": SableLook.glyph(app) || "bell",
                    "label": label,
                    "unread": hub.sources.find(s => s.app === app)?.unread ?? 0
                });
        const everything = {
            "app": "",
            "view": "",
            "icon": "tray",
            "label": qsTr("Hub"),
            "unread": unreadCount
        };
        const priority = {
            "app": "",
            "view": "priority",
            "icon": "star",
            "label": qsTr("Priority"),
            "unread": priorityCount
        };
        return [everything, priority].concat(always.map(app => row(app, hub.accountFor(app))), hub.sources.filter(s => always.indexOf(s.app) < 0).map(s => row(s.app, s.label)));
    }

    signal framesRequested

    color: SableLook.black

    // Back: true when it closed something here.
    function back() {
        if (menuOpen)
            menuOpen = false;
        else if (accountsOpen)
            accountsOpen = false;
        else if (replyTo !== null)
            replyTo = null;
        else if (selecting)
            stopSelecting();
        else if (view !== "" || hub.filterApp !== "")
            show("", "");
        else
            return false;
        return true;
    }

    function reset() {
        menuOpen = false;
        accountsOpen = false;
        replyTo = null;
        stopSelecting();
    }

    function show(view, app) {
        root.view = view;
        hub.filterApp = app;
        accountsOpen = false;
        stopSelecting();
        list.positionViewAtBeginning();
    }

    function stopSelecting() {
        selecting = false;
        selected = [];
    }

    function toggle(id) {
        selected = selected.indexOf(id) >= 0 ? selected.filter(other => other !== id) : selected.concat([id]);
    }

    // Runs `run` for a row, and for each message it stands for.
    function forRow(id, run) {
        for (const each of (threads[id] ?? []).map(n => n.id).concat(threads[id] ? [] : [id]))
            run(each);
    }

    // Who sent `n`: a contact is the same person in every app, by the number,
    // or for a mail the address; its name is anyone's to write. Others are
    // known within their app only. "" for calls and what no person sent.
    function senderOf(n) {
        const text = String(n.tag ?? "").startsWith("sms:");
        const mail = mailApps.indexOf(n.appId) >= 0;
        if (n.appId === "phone" || !n.title)
            return "";
        // Android's chats may count their messages after the name.
        const name = n.title.replace(/\s*\(\d+\s[^()]*\)$/, "");
        const reach = text ? n.replyTarget : mail ? n.sender : name;
        const person = ContactsManager.revision >= 0 && reach ? ContactsManager.personOf(reach) : 0;
        if (person > 0)
            return "person|" + person;
        if (text)
            return n.tag;
        const chat = (n.actions || []).some(action => (action?.key ?? action?.id) === "inline-reply");
        return mail || chat ? SableLook.senderKey(n.appId, (mail && n.sender) || name).toLowerCase() : "";
    }

    function openMenu(title, items) {
        menu = {
            "title": title,
            "items": items
        };
        menuOpen = true;
    }

    function openApp(appId, route) {
        reset();
        NavigationRouter.navigateToDeepLink(appId, route, {});
        if (peeking)
            hub.closed();
    }

    function compose() {
        openMenu(qsTr("New"), [
            {
                "icon": "chat-circle-text",
                "label": qsTr("Message"),
                "run": () => openApp("messages", "")
            },
            {
                "icon": "envelope-simple",
                "label": qsTr("Email"),
                "run": () => openApp("email", "")
            }
        ]);
    }

    function openMore() {
        openMenu(qsTr("Hub"), [
            {
                "icon": "envelope-simple-open",
                "label": qsTr("Mark all read"),
                "run": () => NotificationService.notifications.filter(n => !n.read).forEach(n => NotificationService.markAsRead(n.id))
            },
            {
                "icon": "chat-circle-text",
                "label": SableLook.groupsSenders ? qsTr("Show every message") : qsTr("Group by sender"),
                "run": () => SableLook.setGroupsSenders(!SableLook.groupsSenders)
            },
            {
                "icon": "gear-six",
                "label": qsTr("Hub settings"),
                "run": () => openApp("settings", "notifications")
            },
            {
                "icon": "trash",
                "label": qsTr("Delete all"),
                "last": true,
                "run": () => NotificationService.dismissAllNotifications()
            }
        ]);
    }

    // A row's actions, `n` being its HubRow.
    function openActions(n) {
        const id = n.notifId, appId = n.appId, title = n.title;
        const priority = SableLook.isPriority(appId, title);
        const items = [];
        for (const action of n.actions || []) {
            const key = action?.key ?? action?.id ?? "";
            if (key === "inline-reply") {
                items.unshift({
                    "icon": "arrow-bend-up-left",
                    "label": qsTr("Reply"),
                    "key": "R",
                    "run": () => root.reply(id, title)
                });
            } else if (key !== "" && key !== "default" && action.label) {
                items.push({
                    "icon": key === "call_back" ? "phone" : key === "message" ? "chat-circle-text" : "caret-right",
                    "label": action.label,
                    "run": () => NotificationService.triggerAction(id, key)
                });
            }
        }
        if (!n.isRead)
            items.push({
                "icon": "envelope-simple-open",
                "label": qsTr("Mark read"),
                "key": "O",
                "run": () => root.forRow(id, each => NotificationService.markAsRead(each))
            });
        if (title !== "")
            items.push({
                "icon": "star",
                "label": priority ? qsTr("Remove from Priority") : qsTr("Add to Priority"),
                "run": () => SableLook.setPriority(appId, title, !priority)
            });
        if (!n.ongoing)
            items.push({
                "icon": "trash",
                "label": qsTr("Delete"),
                "last": true,
                "run": () => root.forRow(id, each => NotificationService.dismissNotification(each))
            });
        openMenu(title || n.account, items);
    }

    // Opens a row. One that stands for several conversations or mails asks
    // which: opening it reads that one, not the rest.
    function open(id, appId) {
        const chats = [];
        for (const n of threads[id] ?? []) {
            const mail = mailApps.indexOf(n.appId) >= 0;
            const chat = mail ? "" : n.appId + "|" + (n.tag ?? "");
            const same = mail ? undefined : chats.find(c => c.chat === chat);
            if (same)
                same.rows.push(n);
            else
                chats.push({
                    "chat": chat,
                    "rows": [n]
                });
        }
        const openChat = rows => {
            hub.openNotification(rows[0].id, rows[0].appId);
            rows.slice(1).forEach(n => NotificationService.markAsRead(n.id));
        };
        if (chats.length === 0)
            hub.openNotification(id, appId);
        else if (chats.length === 1)
            openChat(chats[0].rows);
        else
            openMenu(threads[id][0].title, chats.map(c => ({
                        "icon": SableLook.glyph(c.rows[0].appId) || "chat-circle-text",
                        "label": c.rows[0].body.replace(/\s+/g, " ") || hub.accountFor(c.rows[0].appId),
                        "run": () => openChat(c.rows)
                    })));
    }

    function reply(id, name) {
        replyTo = {
            "id": id,
            "name": name
        };
        replyField.text = "";
        replyField.forceActiveFocus();
    }

    function sendReply() {
        const text = replyField.text.trim();
        if (text === "" || replyTo === null)
            return;
        NotificationService.reply(replyTo.id, text);
        replyTo = null;
    }

    function forSelected(run) {
        for (const id of selected)
            forRow(id, run);
        stopSelecting();
    }

    function shows(id, appId, title, isRead) {
        return folded.indexOf(id) < 0 && passes(appId, title, isRead);
    }

    // Whether the account or tab chosen has it.
    function passes(appId, title, isRead) {
        if (hub.filterApp !== "")
            return appId === hub.filterApp;
        if (view === "unread")
            return !isRead;
        if (view === "mail")
            return mailApps.indexOf(appId) >= 0;
        if (view === "priority")
            return SableLook.isPriority(appId, title);
        return true;
    }

    onAccountsOpenChanged: pointedAccount = -1
    onViewChanged: Qt.callLater(shownFilter.invalidate)

    Connections {
        target: root.hub
        function onFilterAppChanged() {
            Qt.callLater(shownFilter.invalidate);
        }
        // Pulled away or shut: next time it starts at the list.
        function onVisibleChanged() {
            if (!root.hub.visible) {
                root.reset();
                root.view = "";
            }
        }
    }
    Connections {
        target: SableLook
        function onPrioritySendersChanged() {
            Qt.callLater(shownFilter.invalidate);
        }
    }

    SortFilterProxyModel {
        id: shown

        model: NotificationService
        filters: FunctionFilter {
            id: shownFilter

            // The parameters are the model's roles, by name.
            function filter(id: int, appId: string, title: string, isRead: bool): bool {
                return root.shows(id, appId, title, isRead);
            }
        }
        // Newest first; the same second, the later one first.
        sorters: [
            RoleSorter {
                roleName: "timestamp"
                sortOrder: Qt.DescendingOrder
            },
            RoleSorter {
                roleName: "id"
                sortOrder: Qt.DescendingOrder
            }
        ]
    }

    component Label: Text {
        color: SableLook.ink
        font.family: Silica.Theme.fontFamily
        font.pixelSize: SableLook.dp(17)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        maximumLineCount: 1
    }

    component Line: Rectangle {
        width: parent.width
        height: SableLook.hairline
        color: SableLook.line
    }

    component IconButton: MouseArea {
        id: iconButton

        property string iconName
        property string name

        width: SableLook.dp(48)
        height: parent.height
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.onPressAction: iconButton.clicked(null)

        GlyphIcon {
            anchors.centerIn: parent
            name: iconButton.iconName
            size: SableLook.dp(24)
            color: iconButton.pressed ? SableLook.accent : SableLook.ink
        }
    }

    // A line of the accounts or the actions.
    component PanelRow: MouseArea {
        id: panelRow

        property string iconName
        property string label
        property string end
        property color endColor: SableLook.accent
        // The one the list shows, on a band of the accent.
        property bool chosen: false
        property bool pointed: false

        width: parent ? parent.width : 0
        height: SableLook.dp(Constants.isSquareScreen ? 46 : 58)
        Accessible.role: Accessible.Button
        Accessible.name: end === "" ? label : label + ", " + end
        Accessible.onPressAction: panelRow.clicked(null)

        Rectangle {
            anchors.fill: parent
            color: panelRow.chosen ? SableLook.accent : SableLook.line
            visible: panelRow.chosen || panelRow.pressed
        }
        GlyphIcon {
            id: panelIcon

            x: SableLook.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            name: panelRow.iconName
            size: SableLook.dp(23)
            color: panelRow.chosen ? SableLook.black : SableLook.ink
        }
        Label {
            anchors.left: panelIcon.right
            anchors.leftMargin: SableLook.dp(14)
            anchors.right: panelEnd.left
            anchors.rightMargin: SableLook.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            text: panelRow.label
            color: panelRow.chosen ? SableLook.black : SableLook.ink
        }
        Label {
            id: panelEnd

            anchors.right: parent.right
            anchors.rightMargin: SableLook.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            text: panelRow.end
            color: panelRow.chosen ? SableLook.black : panelRow.endColor
            font.pixelSize: SableLook.dp(14)
        }
        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.width: SableLook.dp(2)
            border.color: panelRow.chosen ? SableLook.ink : SableLook.accent
            visible: panelRow.pointed
        }
    }

    component BarButton: MouseArea {
        id: barButton

        property string iconName
        property string label

        height: parent.height
        width: parent.width / 5
        opacity: enabled ? 1 : 0.4
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: barButton.clicked(null)

        Column {
            anchors.centerIn: parent
            spacing: SableLook.dp(1)

            GlyphIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: barButton.iconName
                size: SableLook.dp(25)
                color: barButton.pressed ? SableLook.accent : SableLook.ink
            }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: barButton.label
                color: barButton.pressed ? SableLook.accent : SableLook.ink
                font.pixelSize: SableLook.dp(13)
            }
        }
    }

    component Tab: MouseArea {
        id: tab

        property string label
        property string view
        readonly property bool current: root.view === view && root.hub.filterApp === ""

        width: parent.width / 4
        height: parent.height
        Accessible.role: Accessible.PageTab
        Accessible.name: label
        Accessible.selected: current
        Accessible.onPressAction: tab.clicked(null)
        onClicked: root.show(tab.view, "")

        Label {
            anchors.centerIn: parent
            text: tab.label
            color: tab.current || tab.pressed ? SableLook.ink : SableLook.muted
            font.pixelSize: SableLook.dp(15)
            font.weight: tab.current ? Font.DemiBold : Font.Normal
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: SableLook.dp(2)
            color: SableLook.accent
            visible: tab.current
        }
    }

    // One notification.
    component HubRow: MouseArea {
        id: row

        required property var model
        required property int index
        required property string appId
        required property string title
        required property string body
        required property string icon
        required property var timestamp
        required property bool isRead
        readonly property int notifId: model.id
        // How many messages this row stands for.
        readonly property int messages: root.threads[notifId]?.length ?? 1
        readonly property var actions: model.actions
        readonly property bool ongoing: !!model.ongoing
        readonly property bool missedCall: icon === "phone-x"
        readonly property string account: root.hub.accountFor(appId)
        readonly property bool chosen: root.selecting && root.selected.indexOf(notifId) >= 0
        readonly property string time: Clock.format(new Date(timestamp), SettingsManagerCpp.timeFormat)

        width: ListView.view.width
        height: SableLook.dp(Constants.isSquareScreen ? 56 : 68)
        Accessible.role: Accessible.ListItem
        Accessible.name: [isRead ? "" : qsTr("New"), title || account, messages > 1 ? qsTr("%n messages", "", messages) : "", body, time].filter(t => t !== "").join(", ")
        Accessible.onPressAction: row.clicked(null)

        onClicked: {
            ListView.view.currentIndex = index;
            if (root.selecting)
                root.toggle(notifId);
            else
                root.open(notifId, appId);
        }
        onPressAndHold: {
            HapticManager.tick();
            ListView.view.currentIndex = index;
            if (!root.selecting)
                root.openActions(row);
        }

        Rectangle {
            anchors.fill: parent
            color: SableLook.raised
            visible: row.pressed || row.chosen
        }
        Rectangle {
            objectName: "unreadEdge"
            width: SableLook.dp(3)
            height: parent.height
            color: SableLook.accent
            visible: !row.isRead
        }

        Item {
            id: lead

            readonly property string glyph: root.selecting ? (row.chosen ? "check-square" : "square") : row.missedCall ? "phone-x" : SableLook.glyph(row.appId)

            x: SableLook.dp(16)
            width: SableLook.dp(28)
            height: parent.height

            GlyphIcon {
                objectName: "rowGlyph"
                anchors.centerIn: parent
                name: lead.glyph
                size: SableLook.dp(24)
                color: row.chosen ? SableLook.accent : row.missedCall && !root.selecting ? SableLook.alert : SableLook.ink
                visible: lead.glyph !== ""
            }
            // Another app's own icon, or a bell.
            NotificationIcon {
                anchors.centerIn: parent
                source: AppModel.count === 0 ? "" : AppModel.findById(row.appId).icon || ""
                size: SableLook.dp(24)
                color: SableLook.ink
                visible: lead.glyph === ""
            }
        }

        Column {
            anchors.left: lead.right
            anchors.leftMargin: SableLook.dp(12)
            anchors.right: timeLabel.left
            anchors.rightMargin: SableLook.dp(12)
            anchors.verticalCenter: parent.verticalCenter

            Label {
                width: parent.width
                text: (row.title || row.account) + (row.messages > 1 ? " (%1)".arg(row.messages) : "")
                font.weight: row.isRead ? Font.Normal : Font.DemiBold
            }
            Label {
                width: parent.width
                text: row.body.replace(/\s+/g, " ")
                color: row.missedCall ? SableLook.alert : SableLook.muted
                font.pixelSize: SableLook.dp(14)
                visible: text !== ""
            }
        }
        Label {
            id: timeLabel

            anchors.right: parent.right
            anchors.rightMargin: SableLook.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            text: row.time
            color: row.isRead ? SableLook.muted : SableLook.accent
            font.pixelSize: SableLook.dp(13)
        }

        Line {
            anchors.bottom: parent.bottom
        }
        // How far a download or an update is.
        Rectangle {
            objectName: "rowProgress"
            anchors.bottom: parent.bottom
            width: row.width * Math.max(0, Math.min(1, row.model.progress))
            height: SableLook.dp(2)
            color: SableLook.accent
            visible: row.ongoing && row.model.progress >= 0
        }
        // Where the trackpad or the keyboard is.
        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.width: SableLook.dp(2)
            border.color: SableLook.accent
            visible: row.index === root.pointed || (row.ListView.isCurrentItem && row.ListView.view.activeFocus)
        }
    }

    // One step of the trackpad down the rows, as MarathonHub's: the first only
    // shows where it is, and a step right returns 1 for the pages to move on.
    // A step left opens the accounts, and one right shuts them.
    function trackpadStep(dx, dy) {
        if (accountsOpen) {
            if (dx > 0)
                accountsOpen = false;
            else if (dx === 0) {
                pointedAccount = pointedAccount < 0 ? 0 : Math.max(0, Math.min(accounts.length, pointedAccount + dy));
                if (pointedAccount < accounts.length)
                    accountList.positionViewAtIndex(pointedAccount, ListView.Contain);
                HapticManager.light();
            }
            return 0;
        }
        if (menuOpen)
            return 0;
        if (dx < 0) {
            accountsOpen = true;
            pointedAccount = 0;
            return 0;
        }
        if (dx > 0)
            return dx;
        if (list.count === 0)
            return 0;
        if (pointed < 0 || pointed >= list.count) {
            pointed = Math.max(0, list.indexAt(list.width / 2, list.contentY + SableLook.dp(20)));
            return 0;
        }
        const next = Math.max(0, Math.min(list.count - 1, pointed + dy));
        if (next !== pointed) {
            pointed = next;
            list.positionViewAtIndex(next, ListView.Contain);
            HapticManager.light();
        }
        return 0;
    }

    function trackpadActivate() {
        const row = list.itemAtIndex(pointed) as HubRow;
        if (accountsOpen) {
            if (pointedAccount === accounts.length)
                openApp("settings", "notifications");
            else if (pointedAccount >= 0)
                show(accounts[pointedAccount].view, accounts[pointedAccount].app);
            return;
        }
        if (menuOpen)
            return;
        if (row)
            row.clicked(null);
        else
            trackpadStep(0, 0);
    }

    function canReply(row) {
        for (const action of row.actions || []) {
            if ((action?.key ?? action?.id) === "inline-reply")
                return true;
        }
        return false;
    }

    component Panel: Rectangle {
        y: header.y
        height: bar.y + bar.height - y
        color: SableLook.black

        // Keeps taps off what is under it.
        MouseArea {
            anchors.fill: parent
        }
    }

    // The list slides aside with the finger, as BlackBerry 10's: right off the
    // accounts, which lie still under its left side, and left off the menu,
    // which only a button or a held row opens. Shut and dragged left it stays,
    // and the drag is the pages'.
    Flickable {
        id: sheet

        objectName: "hubSheet"

        // Where the list covers the whole Hub.
        readonly property real shut: root.accountsWidth
        readonly property real target: root.accountsOpen ? 0 : root.menuOpen ? shut + root.menuWidth : shut
        property real grabbedAt: shut

        // Goes to where it belongs.
        function settle() {
            slide.stop();
            slide.to = target;
            slide.start();
        }

        // Let go: a third of the way, or a flick, is enough.
        function letGo() {
            const moved = contentX - grabbedAt;
            const speed = horizontalVelocity;
            cancelFlick();
            if (root.menuOpen) {
                if (moved < -root.menuWidth / 3 || speed < -500)
                    root.menuOpen = false;
            } else if (root.accountsOpen) {
                if (moved > root.accountsWidth / 3 || speed > 500)
                    root.accountsOpen = false;
            } else if (moved < -root.accountsWidth / 3 || speed < -500) {
                HapticManager.tick();
                root.accountsOpen = true;
            }
            settle();
        }

        anchors.fill: parent
        contentWidth: shut + width + (root.menuOpen || contentX > shut ? root.menuWidth : 0)
        contentHeight: height
        contentX: shut
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        synchronousDrag: true
        // A finger still holding the row whose menu slides in lets go of the list.
        interactive: !slide.running
        onTargetChanged: settle()
        onDraggingChanged: {
            if (dragging) {
                slide.stop();
                grabbedAt = contentX;
            } else {
                letGo();
            }
        }
        onWidthChanged: {
            slide.stop();
            contentX = target;
        }

        NumberAnimation {
            id: slide

            target: sheet
            property: "contentX"
            duration: MMotion.ms(250)
            easing.type: Easing.OutCubic
        }

        Panel {
            id: accountsPanel

            objectName: "hubAccountsPanel"
            x: sheet.contentX
            width: root.accountsWidth
            visible: sheet.contentX < sheet.shut

            ListView {
                id: accountList

                objectName: "accountList"
                anchors.top: parent.top
                anchors.bottom: settingsRow.top
                width: parent.width
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.accounts
                delegate: PanelRow {
                    required property var modelData
                    required property int index

                    iconName: modelData.icon
                    label: modelData.label
                    end: modelData.unread > 0 ? modelData.unread : ""
                    chosen: root.view === modelData.view && root.hub.filterApp === modelData.app
                    pointed: root.pointedAccount === index
                    onClicked: root.show(modelData.view, modelData.app)

                    Line {
                        anchors.bottom: parent.bottom
                    }
                }
            }
            PanelRow {
                id: settingsRow

                anchors.bottom: parent.bottom
                iconName: "gear-six"
                label: qsTr("Hub settings")
                pointed: root.pointedAccount === root.accounts.length
                onClicked: root.openApp("settings", "notifications")

                Line {}
            }
        }

        Panel {
            id: menuPanel

            // The items that go at the panel's foot, and the rest.
            readonly property var items: root.menu?.items ?? []

            objectName: "hubMenu"
            x: sheet.contentX + root.width - width
            width: root.menuWidth
            visible: sheet.contentX > sheet.shut

            function run(item) {
                root.menuOpen = false;
                item.run();
            }

            Label {
                id: menuTitle

                x: SableLook.dp(16)
                width: parent.width - 2 * x
                height: SableLook.dp(36)
                verticalAlignment: Text.AlignVCenter
                text: root.menu?.title ?? ""
                color: SableLook.muted
                font.pixelSize: SableLook.dp(15)
            }
            Line {
                anchors.top: menuTitle.bottom
            }
            Flickable {
                anchors.top: menuTitle.bottom
                anchors.topMargin: SableLook.hairline
                anchors.bottom: lastItems.top
                width: parent.width
                contentHeight: menuColumn.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: menuColumn

                    width: parent.width

                    Repeater {
                        objectName: "menuRows"
                        model: menuPanel.items.filter(item => !item.last)

                        PanelRow {
                            required property var modelData

                            iconName: modelData.icon
                            label: modelData.label
                            end: Constants.isSquareScreen ? modelData.key ?? "" : ""
                            endColor: SableLook.muted
                            onClicked: menuPanel.run(modelData)
                        }
                    }
                }
            }
            Column {
                id: lastItems

                anchors.bottom: parent.bottom
                width: parent.width

                Repeater {
                    objectName: "menuLastRows"
                    model: menuPanel.items.filter(item => item.last)

                    PanelRow {
                        required property var modelData

                        iconName: modelData.icon
                        label: modelData.label
                        onClicked: menuPanel.run(modelData)

                        Line {}
                    }
                }
            }
            Rectangle {
                width: SableLook.hairline
                height: parent.height
                color: SableLook.outline
            }
        }

        Rectangle {
            id: page

            objectName: "hubPage"
            x: sheet.shut
            width: sheet.width
            height: sheet.height
            color: SableLook.black

            Item {
                id: header

                // As a page it starts under the status bar, as the peek behind it.
                y: root.peeking ? Constants.statusBarHeight : 0
                width: parent.width
                height: SableLook.dp(Constants.isSquareScreen ? 46 : 60)

                IconButton {
                    id: accountsButton

                    objectName: "hubAccounts"
                    x: SableLook.dp(4)
                    iconName: root.selecting ? "x" : "list"
                    name: root.selecting ? qsTr("Cancel") : qsTr("Accounts")
                    onClicked: {
                        if (root.selecting)
                            root.stopSelecting();
                        else
                            root.accountsOpen = true;
                    }
                }
                Label {
                    objectName: "hubHeading"
                    anchors.left: accountsButton.right
                    anchors.leftMargin: SableLook.dp(8)
                    anchors.right: searchButton.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.heading
                    font.pixelSize: SableLook.dp(Constants.isSquareScreen ? 21 : 24)
                }
                IconButton {
                    id: searchButton

                    objectName: "hubSearch"
                    anchors.right: parent.right
                    anchors.rightMargin: SableLook.dp(4)
                    iconName: "magnifying-glass"
                    name: qsTr("Search")
                    visible: !root.selecting
                    onClicked: {
                        UIStore.openSearch();
                        if (root.peeking)
                            root.hub.closed();
                    }
                }
                Line {
                    anchors.bottom: parent.bottom
                }
            }

            Item {
                id: tabs

                anchors.top: header.bottom
                width: parent.width
                height: SableLook.dp(Constants.isSquareScreen ? 36 : 44)

                Row {
                    anchors.fill: parent

                    Tab {
                        objectName: "tabAll"
                        label: qsTr("All")
                        view: ""
                    }
                    Tab {
                        objectName: "tabPriority"
                        label: qsTr("Priority")
                        view: "priority"
                    }
                    Tab {
                        objectName: "tabUnread"
                        label: qsTr("Unread")
                        view: "unread"
                    }
                    Tab {
                        objectName: "tabMail"
                        label: qsTr("Mail")
                        view: "mail"
                    }
                }
                Line {
                    anchors.bottom: parent.bottom
                }
            }

            ListView {
                id: list

                objectName: "sableHubList"
                anchors.top: tabs.bottom
                anchors.bottom: bar.top
                width: parent.width
                clip: true
                model: shown
                delegate: HubRow {}
                activeFocusOnTab: true
                keyNavigationEnabled: true
                boundsBehavior: Flickable.DragAndOvershootBounds
                onMovementStarted: root.pointed = -1

                // The trackpad's row stays the same message.
                Connections {
                    target: shown

                    function onRowsInserted(parent, first, last) {
                        if (root.pointed >= first)
                            root.pointed += last - first + 1;
                    }
                    function onRowsRemoved(parent, first, last) {
                        if (root.pointed > last)
                            root.pointed -= last - first + 1;
                    }
                }
                Accessible.role: Accessible.List

                Keys.onPressed: event => {
                    event.accepted = true;
                    if (event.key === Qt.Key_T || event.key === Qt.Key_B) {
                        currentIndex = event.key === Qt.Key_T ? 0 : count - 1;
                        return;
                    }
                    if (event.key === Qt.Key_Space) {
                        // The line at the page's edge goes to the other one.
                        const up = (event.modifiers & Qt.ShiftModifier) !== 0;
                        const edge = indexAt(width / 2, contentY + (up ? 1 : height - 1));
                        positionViewAtIndex(edge < 0 ? (up ? 0 : count - 1) : edge, up ? ListView.End : ListView.Beginning);
                        const top = indexAt(width / 2, contentY + 1);
                        currentIndex = atYEnd && !up ? count - 1 : Math.max(0, top);
                        return;
                    }
                    const row = currentItem as HubRow;
                    if (!row) {
                        event.accepted = false;
                        return;
                    }
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                        row.clicked(null);
                    else if (event.key === Qt.Key_Menu)
                        root.openActions(row);
                    else if (event.key === Qt.Key_O || event.key === Qt.Key_U)
                        root.forRow(row.notifId, id => NotificationService.markAsRead(id));
                    else if (event.key === Qt.Key_R && root.canReply(row))
                        root.reply(row.notifId, row.title);
                    else if ((event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace) && !row.ongoing)
                        root.forRow(row.notifId, id => NotificationService.dismissNotification(id));
                    else
                        event.accepted = false;
                }

                // Today needs no heading; the days before it have one each.
                section.property: "day"
                section.delegate: Rectangle {
                    id: dayHeading

                    required property string section
                    readonly property string label: section === "" ? "" : root.hub.dayLabel(section)
                    readonly property bool today: label === "" || label === root.hub.dayLabel(Qt.formatDate(new Date(), "yyyy-MM-dd"))

                    width: ListView.view.width
                    height: today ? 0 : SableLook.dp(30)
                    color: SableLook.heading

                    // The list shows and hides the heading itself.
                    Label {
                        visible: !dayHeading.today
                        x: SableLook.dp(16)
                        anchors.verticalCenter: parent.verticalCenter
                        text: dayHeading.label
                        color: SableLook.muted
                        font.pixelSize: SableLook.dp(13)
                        font.weight: Font.DemiBold
                    }
                    Line {
                        visible: !dayHeading.today
                        anchors.bottom: parent.bottom
                    }
                }

                // Room for the last row to clear the round button.
                footer: Item {
                    width: 1
                    height: SableLook.dp(20)
                }
            }

            Label {
                objectName: "hubEmpty"
                anchors.centerIn: list
                text: root.view === "priority" ? qsTr("Hold a message to add its sender to Priority") : qsTr("Nothing new")
                color: SableLook.muted
                font.pixelSize: SableLook.dp(15)
                visible: list.count === 0
            }

            Rectangle {
                id: bar

                objectName: "hubBar"
                anchors.bottom: parent.bottom
                anchors.bottomMargin: root.peeking ? Constants.safeAreaBottom : 0
                width: parent.width
                height: SableLook.dp(Constants.isSquareScreen ? 56 : 66)
                color: SableLook.raised

                // Keeps taps between the buttons off the list.
                MouseArea {
                    anchors.fill: parent
                }
                Line {}

                Item {
                    anchors.fill: parent
                    visible: !root.selecting && root.replyTo === null

                    BarButton {
                        objectName: "hubFrames"
                        x: parent.width * 0.19 - width / 2
                        iconName: "squares-four"
                        label: qsTr("Frames")
                        onClicked: root.framesRequested()
                    }
                    Rectangle {
                        id: composeDisc

                        anchors.horizontalCenter: parent.horizontalCenter
                        y: -SableLook.dp(16)
                        width: SableLook.dp(54)
                        height: width
                        radius: width / 2
                        color: composeArea.pressed ? SableLook.ink : SableLook.accent
                        border.width: SableLook.dp(4)
                        border.color: SableLook.black

                        GlyphIcon {
                            anchors.centerIn: parent
                            name: "pencil-simple"
                            size: SableLook.dp(25)
                            color: SableLook.black
                        }
                        MouseArea {
                            id: composeArea

                            objectName: "hubCompose"
                            anchors.fill: parent
                            Accessible.role: Accessible.Button
                            Accessible.name: qsTr("New message or email")
                            Accessible.onPressAction: root.compose()
                            onClicked: root.compose()
                        }
                    }
                    BarButton {
                        objectName: "hubSelect"
                        x: parent.width * 0.72 - width / 2
                        iconName: "check-square"
                        label: qsTr("Select")
                        enabled: list.count > 0
                        onClicked: root.selecting = true
                    }
                    BarButton {
                        objectName: "hubMore"
                        x: parent.width * 0.905 - width / 2
                        iconName: "dots-three-vertical"
                        label: qsTr("More")
                        onClicked: root.openMore()
                    }
                }

                Item {
                    anchors.fill: parent
                    visible: root.selecting

                    BarButton {
                        objectName: "hubMarkRead"
                        x: parent.width * 0.3 - width / 2
                        iconName: "envelope-simple-open"
                        label: qsTr("Mark read")
                        enabled: root.selected.length > 0
                        onClicked: root.forSelected(id => NotificationService.markAsRead(id))
                    }
                    BarButton {
                        objectName: "hubDelete"
                        x: parent.width * 0.7 - width / 2
                        iconName: "trash"
                        label: qsTr("Delete")
                        enabled: root.selected.length > 0
                        onClicked: root.forSelected(id => NotificationService.dismissNotification(id))
                    }
                }

                Item {
                    anchors.fill: parent
                    visible: root.replyTo !== null

                    Label {
                        x: SableLook.dp(16)
                        width: parent.width - 2 * x
                        anchors.verticalCenter: parent.verticalCenter
                        text: qsTr("Reply to %1").arg(root.replyTo?.name ?? "")
                        color: SableLook.muted
                        font.pixelSize: SableLook.dp(16)
                        visible: replyField.text === ""
                    }
                    TextInput {
                        id: replyField

                        objectName: "hubReplyField"
                        x: SableLook.dp(16)
                        width: sendButton.x - 2 * x
                        height: parent.height
                        verticalAlignment: TextInput.AlignVCenter
                        clip: true
                        color: SableLook.ink
                        selectionColor: SableLook.accent
                        font.family: Silica.Theme.fontFamily
                        font.pixelSize: SableLook.dp(16)
                        Accessible.role: Accessible.EditableText
                        Accessible.name: qsTr("Reply")
                        onAccepted: root.sendReply()
                        Keys.onEscapePressed: root.replyTo = null
                    }
                    IconButton {
                        id: sendButton

                        objectName: "hubReplySend"
                        anchors.right: parent.right
                        iconName: "paper-plane-right"
                        name: qsTr("Send")
                        enabled: replyField.text.trim() !== ""
                        opacity: enabled ? 1 : 0.4
                        onClicked: root.sendReply()
                    }
                }
            }

            // Its edge, once it is off the side.
            Rectangle {
                x: sheet.contentX < sheet.shut ? 0 : parent.width - width
                y: header.y
                width: SableLook.hairline
                height: bar.y + bar.height - y
                color: SableLook.outline
                visible: sheet.contentX !== sheet.shut
            }

            // Slid aside, a tap on it brings it back.
            MouseArea {
                objectName: "hubShade"
                anchors.fill: parent
                enabled: root.overlayOpen
                onClicked: root.back()
            }
        }
    }
}
