pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0

Page {
    id: page

    // The runner only shares the sync service with apps that hold the system permission.
    readonly property var dav: typeof DavSync !== "undefined" ? DavSync : null

    // The account being checked against its server, and what was typed for it.
    property string checkingId: ""
    property var entered: ({})
    // Google signs in through the browser: waiting for it, and why it didn't.
    property bool browsing: false
    property string trouble: ""
    readonly property bool google: dav !== null && dav.googleReady === true

    Component.onDestruction: if (browsing)
        dav.cancelSignIn()

    function signInToGoogle() {
        trouble = "";
        browsing = true;
        dav.googleSignIn();
    }

    function troubleText(reason) {
        switch (reason) {
        case "cancelled":
            return "";
        case "blocked":
            return qsTr("Your company or school doesn't let this phone sign in to its Google accounts. Its administrator can allow it.");
        case "not_allowed":
            return qsTr("Google needs both calendar boxes ticked on its page. Try again.");
        default:
            return qsTr("Google didn't sign in. Try again.");
        }
    }

    function normalizedUrl(url) {
        const trimmed = url.trim();
        return /^[a-z][a-z0-9+.-]*:\/\//i.test(trimmed) ? trimmed : "https://" + trimmed;
    }

    function addAccount(displayName, baseUrl, username, secret) {
        entered = {
            displayName: displayName,
            baseUrl: baseUrl,
            username: username,
            secret: secret
        };
        const name = displayName.trim() !== "" ? displayName.trim() : username.trim();
        const id = dav.addAccount(name, normalizedUrl(baseUrl), username.trim(), secret, "basic");
        if (id === "")
            openAddDialog(qsTr("Couldn't add the account"));
        else
            checkingId = id;
    }

    onCheckingIdChanged: checkingId !== "" ? checkTimeout.restart() : checkTimeout.stop()

    function openAddDialog(error, preset) {
        const dialog = pageStack.push(Qt.resolvedUrl("AddAccountDialog.qml"), Object.assign({
            error: error || ""
        }, error ? entered : preset || {}));
        dialog.accepted.connect(() => page.addAccount(dialog.displayName, dialog.baseUrl, dialog.username, dialog.secret));
    }

    // Discovery sends nothing for a server with no address book.
    Timer {
        id: checkTimeout

        interval: 30000
        onTriggered: {
            page.checkingId = "";
            Notices.show(qsTr("Account added, but the server didn't confirm it yet"));
        }
    }

    Connections {
        target: page.dav
        ignoreUnknownSignals: true

        function onSignInPage(url) {
            if (page.browsing)
                Qt.openUrlExternally(url);
        }
        function onSignInFailed(reason) {
            page.browsing = false;
            page.trouble = page.troubleText(reason);
        }
        function onAccountDiscovered(accountId) {
            if (page.browsing) {
                page.browsing = false;
                Notices.show(qsTr("Google is signed in"));
                return;
            }
            if (accountId !== page.checkingId)
                return;
            page.checkingId = "";
            Notices.show(qsTr("Account added"));
            page.dav.syncNow();
        }
        function onAccountDiscoveryFailed(accountId, reason) {
            if (accountId !== page.checkingId)
                return;
            page.checkingId = "";
            page.dav.removeAccount(accountId);
            page.openAddDialog(qsTr("Couldn't sign in. Check the server address, username and password."));
        }
    }

    SilicaListView {
        id: view

        objectName: "accountList"
        anchors.fill: parent
        model: page.dav ? page.dav.accounts : []

        header: Column {
            width: view.width

            PageHeader {
                title: qsTr("Accounts")
            }
            Label {
                objectName: "googleState"
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * Theme.horizontalPageMargin
                bottomPadding: Theme.paddingLarge
                visible: text !== ""
                wrapMode: Text.Wrap
                text: page.browsing ? qsTr("Go on in the browser, then come back here.") : page.trouble
                color: page.browsing ? Theme.secondaryColor : Theme.errorColor
            }
            SectionHeader {
                text: page.google ? qsTr("Calendars and contacts") : qsTr("CardDAV and CalDAV")
                visible: view.count > 0
            }
        }

        footer: Column {
            width: view.width
            visible: page.dav !== null && view.count > 0

            SectionHeader {
                text: qsTr("Sync")
            }
            DetailItem {
                objectName: "syncState"
                label: qsTr("Status")
                value: page.dav && page.dav.syncing ? qsTr("Syncing…") : qsTr("Idle")
            }
            DetailItem {
                objectName: "lastSync"
                label: qsTr("Last synced")
                value: page.dav && page.dav.lastSyncMs > 0 ? Format.formatDate(new Date(page.dav.lastSyncMs), Formatter.TimepointRelative) : qsTr("Never")
            }
            DetailItem {
                objectName: "lastError"
                visible: page.dav !== null && page.dav.lastError !== ""
                label: qsTr("Last error")
                value: !page.dav ? "" : page.dav.lastError === "google_sign_in_again" ? qsTr("Google asks you to sign in again: pull down, Add Google account") : page.dav.lastError
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * Theme.horizontalPageMargin
                topPadding: Theme.paddingLarge
                bottomPadding: Theme.paddingLarge
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: page.google ? qsTr("Open an account to mark its calendars Personal or Work. Contacts sync from the others into the phone's address book, not from Google.") : qsTr("Contacts sync into the device's address book. Google needs OAuth2 and isn't supported yet; use Nextcloud, Fastmail, an iCloud app password or Mailbox.org.")
            }
        }

        PullDownMenu {
            visible: page.dav !== null

            MenuItem {
                objectName: "syncItem"
                text: qsTr("Sync now")
                enabled: page.dav !== null && !page.dav.syncing && page.dav.accountCount > 0
                onClicked: page.dav.syncNow()
            }
            MenuItem {
                objectName: "addItem"
                text: page.google ? qsTr("Add another account") : qsTr("Add account")
                enabled: page.checkingId === ""
                onClicked: page.openAddDialog("")
            }
            MenuItem {
                objectName: "addICloudItem"
                text: qsTr("Add iCloud account")
                visible: page.google
                enabled: page.checkingId === ""
                onClicked: page.openAddDialog("", {
                    baseUrl: "https://caldav.icloud.com",
                    displayName: "iCloud"
                })
            }
            MenuItem {
                objectName: "addGoogleItem"
                text: page.browsing ? qsTr("Stop signing in to Google") : qsTr("Add Google account")
                visible: page.google
                onClicked: page.browsing ? page.dav.cancelSignIn() : page.signInToGoogle()
            }
        }

        delegate: ListItem {
            id: item

            required property var modelData
            readonly property bool syncOff: modelData.enabled === false
            readonly property var calendars: modelData.calendars || []

            objectName: "account-" + modelData.id
            contentHeight: Theme.itemSizeMedium
            Accessible.name: modelData.displayName + ", " + modelData.username
            menu: Component {
                ContextMenu {
                    MenuItem {
                        objectName: "enableItem"
                        text: item.syncOff ? qsTr("Turn on sync") : qsTr("Turn off sync")
                        onClicked: page.dav.enableAccount(item.modelData.id, item.syncOff)
                    }
                    MenuItem {
                        objectName: "removeItem"
                        text: qsTr("Remove")
                        onClicked: item.remorseDelete(() => page.dav.removeAccount(item.modelData.id))
                    }
                }
            }
            onClicked: calendars.length > 0 ? pageStack.push(Qt.resolvedUrl("AccountCalendarsPage.qml"), {
                dav: page.dav,
                accountId: modelData.id
            }) : openMenu()

            Column {
                anchors {
                    left: parent.left
                    leftMargin: Theme.horizontalPageMargin
                    right: parent.right
                    rightMargin: Theme.horizontalPageMargin
                    verticalCenter: parent.verticalCenter
                }

                Label {
                    width: parent.width
                    text: item.modelData.displayName
                    truncationMode: TruncationMode.Fade
                    color: item.highlighted ? Theme.highlightColor : Theme.primaryColor
                }
                Label {
                    width: parent.width
                    text: item.modelData.id === page.checkingId ? qsTr("Checking account…") : (item.syncOff ? qsTr("Sync off") + " · " : "") + (item.modelData.username === item.modelData.displayName ? "" : item.modelData.username + " · ") + (item.modelData.authKind === "google" ? qsTr("%n calendar(s)", "", item.calendars.length) : item.modelData.baseUrl)
                    font.pixelSize: Theme.fontSizeExtraSmall
                    truncationMode: TruncationMode.Fade
                    color: item.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                }
            }
        }

        ViewPlaceholder {
            objectName: "placeholder"
            enabled: view.count === 0
            text: page.dav ? qsTr("No accounts") : qsTr("Accounts aren't available")
            hintText: page.dav ? page.google ? qsTr("Pull down to add Google, iCloud or another calendar") : qsTr("Pull down to add a CardDAV or CalDAV account, like Nextcloud") : qsTr("Settings can't reach the sync service on this device")
        }

        VerticalScrollDecorator {}
    }
}
