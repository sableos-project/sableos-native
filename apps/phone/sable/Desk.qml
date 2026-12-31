import QtQuick
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.Configuration 1.0
import Sailfish.Silica 1.0
import "../Phone.js" as Phone
import "People.js" as People
import "ui/Sims.js" as Sims

// What the pages of Phone and Contacts share: the address book by number,
// who is blocked, the speed dial keys, and what can be done with a number or
// a person. `host` is the app: contacts, call(), sendMessage(), pageStack.
QtObject {
    id: desk

    property var host
    readonly property var contacts: host.contacts
    readonly property var names: People.index(contacts)

    property CallRules rules: CallRules {}
    property Rings rings: Rings {}
    property SimRules simRules: SimRules {}

    // { letter: { number, name } }
    property var speedStore: ConfigurationValue {
        key: "/apps/phone/speedDial"
        defaultValue: "{}"
    }
    readonly property var speedKeys: {
        try {
            const keys = JSON.parse(speedStore.value || "{}");
            return keys && typeof keys === "object" ? keys : {};
        } catch (e) {
            return {};
        }
    }
    property var voicemailStore: ConfigurationValue {
        key: "/apps/phone/voicemailNumber"
        defaultValue: ""
    }
    // "last" lists "Chen, Maya" under C; else "Maya Chen" under M.
    property var orderStore: ConfigurationValue {
        key: "/apps/phone/nameOrder"
        defaultValue: "first"
    }
    readonly property bool byLast: orderStore.value === "last"
    readonly property string voicemail: String(voicemailStore.value || "")

    function contactOf(number) {
        return names[People.numberKey(number)] || null;
    }

    function nameOf(number) {
        const contact = contactOf(number);
        return contact ? contact.name : "";
    }

    // The slot to call a number with, 0 to be asked.
    function simFor(number) {
        return simRules.pick(number, contactOf(number), host.callHistory);
    }

    // The menu's lines that say which SIM a number is always called with.
    function simLines(number, name) {
        const who = {
            person: People.numberKey(number)
        };
        const now = simRules.slotOf(who);
        return Sims.lines(Telephony.sims, "call", slot => simRules.set(who, slot, name || Phone.format(number))).map((l, i) => Object.assign(l, {
                key: Telephony.sims[i].slot === now ? qsTr("Now") : ""
            })).concat([
            {
                icon: "menu",
                name: qsTr("As other calls"),
                key: now === 0 ? qsTr("Now") : "",
                act: () => simRules.set(who, 0)
            }
        ]);
    }

    function page(file, properties) {
        return host.pageStack.push(Qt.resolvedUrl(file), Object.assign({
            desk: desk
        }, properties || {}));
    }

    function openPerson(contact) {
        page("PersonPage.qml", {
            contactId: contact.id
        });
    }

    function ringOf(contact) {
        page("RingPage.qml", {
            contactId: contact.id
        });
    }

    function edit(contact, number) {
        page("PersonEditor.qml", {
            contact: contact || null,
            number: number || ""
        });
    }

    function setByLast(on) {
        orderStore.value = on ? "last" : "first";
    }

    function setSpeedKey(letter, number, name) {
        const next = Object.assign({}, speedKeys);
        if (number)
            next[letter] = {
                number: number,
                name: name || ""
            };
        else
            delete next[letter];
        speedStore.value = JSON.stringify(next);
    }

    // A letter was held on a list.
    function speedDial(letter) {
        const entry = speedKeys[letter];
        if (entry)
            host.call(entry.number);
        else
            Notices.show(qsTr("Nothing is on %1 yet. Choose Speed dial in a person's menu.").arg(letter.toUpperCase()));
    }

    function callVoicemail() {
        if (voicemail !== "")
            host.call(voicemail);
        else
            page("NumberDialog.qml", {
                purpose: "voicemail"
            });
    }

    function toggleBlock(number, name) {
        const who = name || Phone.format(number);
        if (rules.isBlocked(number)) {
            rules.unblock(number);
            Notices.show(qsTr("%1 can call again").arg(who));
        } else {
            rules.block(number);
            Notices.show(qsTr("%1 is blocked").arg(who));
        }
    }

    // The menu's lines for a number, whoever has it.
    function numberActions(number, name) {
        return [
            {
                icon: "message",
                name: qsTr("Send message"),
                act: () => host.sendMessage(number)
            },
            {
                icon: "speed",
                name: qsTr("Speed dial"),
                act: () => page("SpeedDialPage.qml", {
                        number: number,
                        name: name || ""
                    })
            },
            Telephony.sims.length > 1 ? {
                icon: "call",
                name: qsTr("SIM for calls"),
                act: () => host.pageStack.currentPage.menu.show(qsTr("SIM for calls"), simLines(number, name))
            } : null,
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

    function callLine(number, what) {
        return {
            icon: "call",
            name: what || qsTr("Call"),
            act: () => host.call(number)
        };
    }

    // Call, and with two SIMs the one that calls do not go by.
    function callLines(number) {
        const sims = Telephony.sims;
        const usual = simFor(number);
        if (sims.length < 2 || usual === 0 || Phone.isEmergency(number))
            return [callLine(number)];
        return [callLine(number)].concat(Sims.lines(sims, "call", slot => host.call(number, slot)).filter((l, i) => sims[i].slot !== usual).map(l => Object.assign(l, {
                name: qsTr("Call with %1").arg(l.name)
            })));
    }

    // Calls a person: their one number, or the one picked from the menu.
    function callPerson(contact, menu) {
        const list = People.numbers(contact);
        if (list.length === 1)
            host.call(list[0].value);
        else if (list.length > 1)
            menu.show(contact.name, list.map(e => callLine(e.value, Phone.kindName(e.type) + "  " + Phone.format(e.value))));
        else
            openPerson(contact);
    }

    function personActions(contact) {
        const first = People.numbers(contact)[0];
        return (first ? callLines(first.value) : []).concat([
            {
                icon: "book",
                name: qsTr("Open contact"),
                act: () => openPerson(contact)
            },
            {
                icon: "favourite",
                name: contact.favorite ? qsTr("Remove from favourites") : qsTr("Add to favourites"),
                act: () => star(contact)
            },
            first ? {
                icon: "bell",
                name: qsTr("Ringtone"),
                act: () => ringOf(contact)
            } : null], first ? numberActions(first.value, contact.name) : []);
    }

    function star(contact) {
        Contacts.updateContact(contact.id, {
            favorite: !contact.favorite
        });
    }
}
