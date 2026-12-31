import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../SettingsLogic.js" as Logic

// The hours one SIM is on, such as a work SIM's.
RowsPage {
    id: page

    property int slot: 1
    readonly property var sim: Logic.simsOf(Modem).find(s => s.slot === page.slot) || Logic.noSim(page.slot)
    readonly property bool on: !!sim.days

    function keep(change) {
        const hours = Object.assign({
            days: sim.days,
            from: sim.from,
            to: sim.to
        }, change);
        Modem.setSimHours(slot, hours.days, hours.from, hours.to);
    }

    function clock(minutes) {
        return Format.formatDate(Logic.timeOfDay(minutes), Formatter.TimeValue);
    }

    function timeRow(id, title, name) {
        return {
            id: id,
            icon: "clock",
            title: title,
            value: clock(sim[name]),
            act: () => {
                const dialog = pageStack.push(timePicker, {
                    hour: Math.floor(sim[name] / 60),
                    minute: sim[name] % 60
                });
                dialog.accepted.connect(() => page.keep({
                        [name]: dialog.hour * 60 + dialog.minute
                    }));
            }
        };
    }

    objectName: "simHoursPage"
    title: qsTr("Only at some hours")
    rows: [
        {
            id: "on",
            icon: "power",
            title: qsTr("Turn this SIM on and off by the clock"),
            detail: qsTr("If you turn it on or off yourself, that holds until the next change"),
            on: on,
            act: () => page.on ? Modem.setSimHours(page.slot, 0, 0, 0) : Modem.setSimHours(page.slot, Logic.WEEKDAYS, 8 * 60, 18 * 60)
        }
    ].concat(on ? [
        {
            id: "days",
            icon: "calendar",
            title: qsTr("Days"),
            value: Logic.dayNames(sim.days),
            choices: [1, 2, 3, 4, 5, 6, 0].map(day => ({
                        name: Qt.locale().dayName(day),
                        on: !!(sim.days & (1 << day)),
                        act: () => {
                            // One day at least.
                            if (page.sim.days !== 1 << day)
                                page.keep({
                                    days: page.sim.days ^ (1 << day)
                                });
                            page.list.opened = "days";
                        }
                    }))
        },
        timeRow("from", qsTr("On from"), "from"), timeRow("to", qsTr("Until"), "to")] : [], [
        {
            id: "about",
            icon: "info",
            note: true,
            title: qsTr("Outside these hours"),
            detail: Modem.dataSim === slot ? qsTr("Mobile data uses this SIM now, so it stays on.") : qsTr("No calls or texts come to it. A call that lasts longer isn't cut off.")
        }
    ])

    Component {
        id: timePicker

        TimePickerDialog {}
    }
}
