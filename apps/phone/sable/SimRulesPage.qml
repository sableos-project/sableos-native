import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "ui"
import "ui/Sims.js" as Sims

// Which SIM some calls go by: the SIM used before, the favourites, numbers
// that start alike and people.
SablePage {
    id: page

    property var desk
    readonly property var rules: desk.simRules
    readonly property var sims: Telephony.sims

    objectName: "simRulesPage"

    function nameOf(rule) {
        const sim = sims.find(s => s.card === rule.card);
        return sim ? Sims.name(sims, sim.slot) : qsTr("A SIM that isn't in the phone");
    }

    // The choices of a SIM for `what`, and to have no rule.
    function choices(what, name, none) {
        const now = rules.slotOf(what);
        return sims.map(s => ({
                    name: Sims.name(sims, s.slot),
                    on: s.slot === now,
                    act: () => rules.set(what, s.slot, name)
                })).concat([
            {
                name: none,
                on: now === 0,
                act: () => rules.set(what, 0)
            }
        ]);
    }

    function ruleRow(rule) {
        const what = rule.start ? {
            start: rule.start
        } : {
            person: rule.person
        };
        return {
            id: rule.start ? "start" + rule.start : "person" + rule.person,
            section: rule.start ? qsTr("Numbers that start with") : qsTr("People"),
            icon: rule.start ? "numbers" : "person",
            title: rule.start ? rule.start : rule.name || Phone.format(rule.person),
            value: nameOf(rule),
            choices: choices(what, rule.name, qsTr("Remove this rule"))
        };
    }

    function addStart() {
        desk.page("NumberDialog.qml", {
            purpose: "start",
            took: text => {
                const start = rules.digits(text);
                if (start === "")
                    return;
                const first = sims.find(s => s.slot !== Telephony.callsSim) || sims[0];
                rules.set({
                    start: start
                }, first.slot);
                list.opened = "start" + start;
            }
        });
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("SIM for some calls")
    }
    RowList {
        id: list

        objectName: "rows"
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        u: page.u
        currentIndex: 0
        rows: [
            {
                id: "again",
                icon: "calls",
                title: qsTr("Same SIM as last time"),
                detail: qsTr("Calls go by the SIM of your last call with that number"),
                on: page.rules.again,
                act: on => page.rules.setAgain(on)
            },
            {
                id: "favourites",
                icon: "favourite",
                title: qsTr("Favourites"),
                value: page.rules.slotOf({
                    group: "favourites"
                }) ? Sims.name(page.sims, page.rules.slotOf({
                    group: "favourites"
                })) : qsTr("As other calls"),
                choices: page.choices({
                    group: "favourites"
                }, "", qsTr("As other calls"))
            }
        ].concat(page.rules.list.filter(r => r.start).map(page.ruleRow), page.rules.list.filter(r => r.person).map(page.ruleRow), [
            {
                id: "about",
                section: " ",
                icon: "info",
                note: true,
                title: qsTr("For one person"),
                detail: qsTr("Hold their name in Phone and choose SIM for calls. You can still pick the other SIM beside Call.")
            }
        ])
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "add",
                icon: "add",
                name: qsTr("Numbers that start with")
            }
        ]
        onPicked: page.addStart()
    }
}
