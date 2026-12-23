pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Mail.js" as Mail
import "ui"
import "ui/Look.js" as Look

// Every account's folders. The menu key on one adds or removes accounts.
SablePage {
    id: page

    property var app
    readonly property var mail: app.mail
    readonly property var rows: {
        const out = [];
        for (const a of mail.accountList) {
            const folders = a.folders || [];
            for (const f of folders.length > 0 ? folders : [null])
                out.push({
                    account: a,
                    folder: f,
                    section: String(a.id)
                });
        }
        return out;
    }
    property Service service: Service {
        service: "org.marathonos.Mail"
        path: "/org/marathonos/Shell/Mail"
        iface: "org.marathonos.Shell.Mail1"
    }

    objectName: "foldersPage"
    onStatusChanged: {
        if (status === PageStatus.Activating)
            mail.accountList.forEach(a => mail.refreshFolders(a.id));
        else if (status === PageStatus.Active && !list.activeFocus)
            enter();
    }

    function enter() {
        const open = rows.findIndex(r => r.folder && r.account.id === mail.currentAccountId && r.folder.id === mail.currentFolderId);
        list.currentIndex = Math.max(0, open);
        list.forceActiveFocus();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    function open(row) {
        if (row.folder)
            app.openFolder(row.account.id, row.folder.id, row.folder.kind);
    }

    function addressOf(id) {
        const a = mail.accountList.find(x => String(x.id) === id);
        return a ? a.address || a.name : "";
    }

    function showMenu(row) {
        menu.show(row ? addressOf(String(row.account.id)) : "", [
            {
                icon: "add",
                name: qsTr("Add an account"),
                act: () => page.app.addAccount()
            },
            row ? {
                icon: "delete",
                name: qsTr("Remove this account"),
                act: () => removing.execute(qsTr("Removing %1").arg(page.addressOf(String(row.account.id))), () => page.service.ask("RemoveAccount", "s", [String(row.account.id)]))
            } : null]);
    }

    keyed: event => {
        if (event.key === Qt.Key_Menu) {
            showMenu(rows[list.currentIndex]);
            return true;
        }
        return false;
    }

    RemorsePopup {
        id: removing
    }
    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Folders")
        icon: "menu"
        iconName: qsTr("More")
        onIconClicked: page.showMenu(page.rows[list.currentIndex])
    }
    SilicaListView {
        id: list

        objectName: "folders"
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.rows
        section.property: "section"
        section.delegate: ListHeading {
            required property string section

            u: page.u
            text: page.addressOf(section)
        }
        delegate: ListRow {
            id: row

            required property var modelData
            readonly property var folder: modelData.folder
            readonly property bool current: folder !== null && modelData.account.id === page.mail.currentAccountId && folder.id === page.mail.currentFolderId
            // The Outbox and Drafts count what is in them, the others what is unread.
            readonly property int shown: !folder ? 0 : folder.kind === "outbox" || folder.kind === "drafts" ? folder.count : folder.unread

            objectName: "folderRow"
            width: list.width
            contentHeight: 46 * u
            u: page.u
            lead: 56
            strong: current
            title: folder ? folder.name : qsTr("Folders appear after the first check")
            trailing: shown > 0 ? shown : ""
            trailingColor: Look.accent
            onClicked: page.open(modelData)
            onMenuRequested: page.showMenu(modelData)

            SableIcon {
                x: 18 * row.u
                y: (row.contentHeight - height) / 2
                visible: row.folder !== null
                name: row.folder ? Mail.folderIcon(row.folder.kind) : ""
                size: 23 * row.u
                color: row.current ? Look.accent : Look.ink
            }
        }

        VerticalScrollDecorator {}
    }
}
