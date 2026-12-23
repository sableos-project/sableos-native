import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Sailfish.Share 1.0
import "sable"
import "sable/ui"

// Contacts, the address book on its own. Its pages are Phone's
// (apps/phone/sable), linked here; a call goes to Phone, which asks once
// more before it dials, as it does for every other app.
ApplicationWindow {
    id: root

    property bool hasContactsPermission: false
    readonly property var contacts: hasContactsPermission ? Contacts.contacts : []

    property var desk: Desk {
        host: root
    }
    // Reads contact files.
    property var files: Service {
        name: "Contacts"
    }

    // From the share sheet, as Files offers for a .vcf.
    function receiveShare(resources) {
        const file = resources.find(r => r.filePath);
        activate();
        requestContacts();
        if (file)
            desk.page("ImportPage.qml", {
                path: String(file.filePath)
            });
    }

    function requestContacts() {
        if (hasContactsPermission)
            return;
        if (Permissions.hasPermission(appId, "contacts"))
            hasContactsPermission = true;
        else
            Permissions.requestPermission(appId, "contacts");
    }

    function call(number) {
        Navigation.launchAppWithRoute("phone", "/call", JSON.stringify({
            number: number
        }));
    }

    function sendMessage(number) {
        Navigation.launchAppWithRoute("messages", "conversation", JSON.stringify({
            number: number,
            name: desk.nameOf(number)
        }));
    }

    appId: "contacts"

    ShareProvider {
        method: "vcard"
        capabilities: ["text/vcard", "text/x-vcard", "text/directory"]
        onTriggered: resources => root.receiveShare(resources)
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: root.contacts.length === 1 ? qsTr("1 contact") : qsTr("%1 contacts").arg(root.contacts.length)
                icon.source: "image://theme/icon-l-people"
            }
        }
    }

    initialPage: Component {
        ContactsPage {
            desk: root.desk
        }
    }

    Connections {
        target: Permissions

        function onPermissionGranted(appId, permission) {
            if (appId === root.appId && permission === "contacts")
                root.hasContactsPermission = true;
        }
        function onPermissionDenied(appId, permission) {
            if (appId === root.appId && permission === "contacts")
                root.hasContactsPermission = false;
        }
    }
}
