import QtQuick
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Sailfish.Silica 1.0
import "People.js" as People

// What the pages of Messages share: the address book by number, Phone's list
// of who is blocked, and what can be done with a number. `host` is the app.
QtObject {
    id: desk

    property var host
    readonly property var contacts: Contacts.contacts || []
    readonly property var names: People.index(contacts)
    property CallRules rules: CallRules {}

    function call(number) {
        Navigation.launchAppWithRoute("phone", "/call", JSON.stringify({
            number: number
        }));
    }

    function toggleBlock(number, name) {
        const on = !rules.isBlocked(number);
        if (on)
            rules.block(number);
        else
            rules.unblock(number);
        Notices.show((on ? qsTr("%1 is blocked, for calls too") : qsTr("%1 can write and call again")).arg(name));
    }

    // A name for a sender ("BANK") cannot be called, kept or blocked.
    function numberActions(number, name) {
        if (People.numberKey(number) === "")
            return [];
        const known = names[People.numberKey(number)];
        return [
            {
                icon: "call",
                name: qsTr("Call"),
                act: () => call(number)
            },
            {
                icon: known ? "book" : "add-person",
                name: known ? qsTr("Open contact") : qsTr("Add to contacts"),
                act: () => Navigation.launchAppWithRoute("phone", "/contact", JSON.stringify({
                        number: number
                    }))
            },
            {
                icon: "copy",
                name: qsTr("Copy number"),
                act: () => {
                    Clipboard.text = number;
                    Notices.show(qsTr("Copied"));
                }
            },
            {
                icon: "block",
                name: rules.isBlocked(number) ? qsTr("Unblock") : qsTr("Block"),
                act: () => toggleBlock(number, name)
            }
        ];
    }
}
