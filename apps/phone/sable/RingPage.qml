import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "People.js" as People
import "ui"
import "ui/Sims.js" as Sims

// The ringtone and vibration of one person or of a group of callers, with
// two SIMs also for calls to one of them.
SablePage {
    id: page

    property var desk
    // As `Rings` names them; "person" with the contact's id.
    property string group: "person"
    property int contactId: -1
    readonly property var contact: desk.contacts.find(c => c.id === contactId) || null
    readonly property var numbers: contact ? People.numbers(contact).map(n => n.value) : []
    readonly property var rings: desk.rings
    readonly property var slots: [0].concat(rings.sims.length > 1 ? rings.sims.map(s => s.slot) : [])

    objectName: "ringPage"

    function choice(name, on, change, tone, vibration, slot) {
        return {
            name: name,
            on: on,
            act: () => {
                rings.set(group, numbers, slot, change);
                Telephony.previewRing(tone, vibration);
            }
        };
    }

    function rowsFor(slot) {
        const now = rings.rule(group, numbers, slot);
        const section = slots.length < 2 ? "" : slot === 0 ? qsTr("Either SIM") : Sims.name(rings.sims, slot);
        const usual = slot === 0 && group !== "all" ? qsTr("As other calls") : slot === 0 ? "" : qsTr("As with either SIM");
        const tones = {
            id: "tone" + slot,
            section: section,
            icon: "bell",
            title: qsTr("Ringtone"),
            value: rings.toneName(now.tone) || usual,
            choices: [choice(usual, rings.toneName(now.tone) === "", {
                    tone: ""
                }, "", "", slot)].concat(rings.tones.map(t => choice(t.name, t.id === now.tone, {
                    tone: t.id
                }, t.id, "", slot)))
        };
        // The phone's own ringtone is in Settings.
        const phones = {
            id: "tone0",
            section: section,
            icon: "bell",
            title: qsTr("Ringtone"),
            detail: qsTr("In Settings, under Sound")
        };
        const vibrates = {
            id: "vibration" + slot,
            section: section,
            icon: "vibrate",
            title: qsTr("Vibration"),
            value: rings.vibrationName(now.vibration) || usual || rings.vibrationName("long"),
            choices: (usual === "" ? [] : [choice(usual, now.vibration === "", {
                        vibration: ""
                    }, "", "", slot)]).concat(rings.vibrations.map(v => choice(rings.vibrationName(v), v === (now.vibration || (usual === "" ? "long" : "")), {
                    vibration: v
                }, "", v, slot)))
        };
        return [group === "all" && slot === 0 ? phones : tones, vibrates];
    }

    onStatusChanged: {
        if (status === PageStatus.Active)
            list.focusRow(list.currentIndex);
        else if (status === PageStatus.Deactivating)
            Telephony.previewRing("", "");
    }
    Component.onCompleted: rings.refresh()

    keyed: event => (event.key === Qt.Key_Escape || event.key === Qt.Key_Back) && list.back()

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.group === "favourites" ? qsTr("Favourites") : page.group === "unknown" ? qsTr("Not in contacts") : page.group === "all" ? qsTr("Everyone") : page.contact ? page.contact.name : ""
        note: qsTr("Ringtone")
    }
    RowList {
        id: list

        objectName: "rows"
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        u: page.u
        currentIndex: 0
        rows: page.slots.reduce((all, slot) => all.concat(page.rowsFor(slot)), [])
    }
}
