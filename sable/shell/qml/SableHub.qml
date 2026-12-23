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

    // While one is open the pages stay put.
    readonly property bool overlayOpen: accountsOpen || menuOpen

    readonly property var mailApps: ["email", "mail"]
    readonly property int unreadCount: hub.sources.reduce((sum, s) => sum + s.unread, 0)
    readonly property int priorityCount: {
        const senders = SableLook.prioritySenders;
        return NotificationService.notifications.filter(n => !n.read && senders.indexOf(SableLook.senderKey(n.appId, n.title)) >= 0).length;
    }
    readonly property string heading: {
        if (selecting)
            return qsTr("%n selected", "", selected.length);
        if (hub.filterApp !== "")
            return hub.accountFor(hub.filterApp);
        return qsTr("Hub");
    }

    // The accounts: the ones everybody has, then every other app in the list.
    readonly property var accounts: {
        const always = ["messages", "email", "phone"];
        const rows = always.map(app => ({
                    "app": app,
                    "label": hub.accountFor(app),
                    "unread": hub.sources.find(s => s.app === app)?.unread ?? 0
                }));
        return rows.concat(hub.sources.filter(s => always.indexOf(s.app) < 0));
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
                "run": () => NotificationService.markAsRead(id)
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
                "run": () => NotificationService.dismissNotification(id)
            });
        openMenu(title || n.account, items);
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
            run(id);
        stopSelecting();
    }

    function shows(appId, title, isRead) {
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
            function filter(appId: string, title: string, isRead: bool): bool {
                return root.shows(appId, title, isRead);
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
        property bool chosen: false

        width: parent ? parent.width : 0
        height: SableLook.dp(Constants.isSquareScreen ? 46 : 58)
        Accessible.role: Accessible.Button
        Accessible.name: end === "" ? label : label + ", " + end
        Accessible.onPressAction: panelRow.clicked(null)

        Rectangle {
            anchors.fill: parent
            color: SableLook.line
            visible: panelRow.pressed
        }
        GlyphIcon {
            id: panelIcon

            x: SableLook.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            name: panelRow.iconName
            size: SableLook.dp(23)
            color: panelRow.chosen ? SableLook.accent : SableLook.ink
        }
        Label {
            anchors.left: panelIcon.right
            anchors.leftMargin: SableLook.dp(14)
            anchors.right: panelEnd.left
            anchors.rightMargin: SableLook.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            text: panelRow.label
            color: panelRow.chosen ? SableLook.accent : SableLook.ink
        }
        Label {
            id: panelEnd

            anchors.right: parent.right
            anchors.rightMargin: SableLook.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            text: panelRow.end
            color: panelRow.endColor
            font.pixelSize: SableLook.dp(14)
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
        readonly property var actions: model.actions
        readonly property bool ongoing: !!model.ongoing
        readonly property bool missedCall: icon === "phone-x"
        readonly property string account: root.hub.accountFor(appId)
        readonly property bool chosen: root.selecting && root.selected.indexOf(notifId) >= 0
        readonly property string time: Clock.format(new Date(timestamp), SettingsManagerCpp.timeFormat)

        width: ListView.view.width
        height: SableLook.dp(Constants.isSquareScreen ? 56 : 68)
        Accessible.role: Accessible.ListItem
        Accessible.name: [isRead ? "" : qsTr("New"), title || account, body, time].filter(t => t !== "").join(", ")
        Accessible.onPressAction: row.clicked(null)

        onClicked: {
            ListView.view.currentIndex = index;
            if (root.selecting)
                root.toggle(notifId);
            else
                root.hub.openNotification(notifId, appId);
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
                text: row.title || row.account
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
        Accessible.role: Accessible.List

        Keys.onPressed: event => {
            const row = currentItem as HubRow;
            if (!row)
                return;
            event.accepted = true;
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                row.clicked(null);
            else if (event.key === Qt.Key_Menu)
                root.openActions(row);
            else if (event.key === Qt.Key_O)
                NotificationService.markAsRead(row.notifId);
            else if (event.key === Qt.Key_R && root.canReply(row))
                root.reply(row.notifId, row.title);
            else if ((event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace) && !row.ongoing)
                NotificationService.dismissNotification(row.notifId);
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
            visible: !today
            color: "#0B0B0B"

            Label {
                x: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                text: dayHeading.label
                color: SableLook.muted
                font.pixelSize: SableLook.dp(13)
                font.weight: Font.DemiBold
            }
            Line {
                anchors.bottom: parent.bottom
            }
        }

        // Room for the last row to clear the round button.
        footer: Item {
            width: 1
            height: SableLook.dp(20)
        }
    }

    // One step of the trackpad down the rows, as MarathonHub's: the first only
    // shows where it is, and a step right returns 1 for the pages to move on.
    function trackpadStep(dx, dy) {
        if (overlayOpen)
            return 0;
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
        if (overlayOpen)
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
        anchors.bottomMargin: root.peeking ? Constants.navBarHeight : 0
        width: parent.width
        height: Constants.isSquareScreen ? Constants.bottomBarHeight : SableLook.dp(66)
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

    // Beside an open panel, a tap closes it.
    Rectangle {
        anchors.fill: parent
        color: SableLook.black
        opacity: 0.55
        visible: root.overlayOpen

        MouseArea {
            objectName: "hubShade"
            anchors.fill: parent
            onClicked: root.back()
        }
    }

    component Panel: Rectangle {
        property bool open: false

        y: header.y
        height: bar.y + bar.height - y
        color: SableLook.raised
        visible: open

        // Keeps taps off the shade.
        MouseArea {
            anchors.fill: parent
        }
    }

    Panel {
        id: accountsPanel

        objectName: "hubAccountsPanel"
        width: SableLook.dp(300)
        open: root.accountsOpen

        Label {
            id: accountsTitle

            x: SableLook.dp(16)
            y: SableLook.dp(12)
            text: qsTr("Accounts")
            font.pixelSize: SableLook.dp(18)
        }
        Flickable {
            anchors.top: accountsTitle.bottom
            anchors.topMargin: SableLook.dp(6)
            anchors.bottom: settingsLine.top
            width: parent.width
            contentHeight: accountsColumn.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: accountsColumn

                width: parent.width

                PanelRow {
                    objectName: "accountAll"
                    iconName: "tray"
                    label: qsTr("All accounts")
                    end: root.unreadCount > 0 ? root.unreadCount : ""
                    chosen: root.view === "" && root.hub.filterApp === ""
                    onClicked: root.show("", "")
                }
                PanelRow {
                    objectName: "accountPriority"
                    iconName: "star"
                    label: qsTr("Priority")
                    end: root.priorityCount > 0 ? root.priorityCount : ""
                    chosen: root.view === "priority" && root.hub.filterApp === ""
                    onClicked: root.show("priority", "")
                }
                Repeater {
                    objectName: "accountRows"
                    model: root.accounts

                    PanelRow {
                        required property var modelData

                        iconName: SableLook.glyph(modelData.app) || "bell"
                        label: modelData.label
                        end: modelData.unread > 0 ? modelData.unread : ""
                        chosen: root.hub.filterApp === modelData.app
                        onClicked: root.show("", modelData.app)
                    }
                }
            }
        }
        Line {
            id: settingsLine

            anchors.bottom: settingsRow.top
        }
        PanelRow {
            id: settingsRow

            anchors.bottom: parent.bottom
            iconName: "gear-six"
            label: qsTr("Hub settings")
            onClicked: root.openApp("settings", "notifications")
        }
    }

    Panel {
        id: menuPanel

        // The items that go at the panel's foot, and the rest.
        readonly property var items: root.menu?.items ?? []

        objectName: "hubMenu"
        anchors.right: parent.right
        width: SableLook.dp(236)
        open: root.menuOpen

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
}
