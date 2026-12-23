pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../Phone.js" as Phone
import "ui"
import "ui/Look.js" as Look

// Blocked callers: what happens to hidden and unknown ones, and the blocked
// numbers and ranges.
SablePage {
    id: page

    property var desk
    readonly property var rules: desk.rules
    readonly property var rows: [
        {
            section: "rules",
            kind: "hidden",
            value: rules.hidden
        },
        {
            section: "rules",
            kind: "unknown",
            value: rules.unknown
        }
    ].concat(rules.starts.map(s => ({
                section: "blocked",
                kind: "range",
                value: s
            })), rules.numbers.map(n => ({
                section: "blocked",
                kind: "number",
                value: n
            })))

    objectName: "rulesPage"

    function howName(how) {
        return how === "block" ? qsTr("Block") : how === "quiet" ? qsTr("No sound") : qsTr("Ring");
    }

    function open(row) {
        if (row.kind === "hidden" || row.kind === "unknown") {
            const set = how => row.kind === "hidden" ? rules.setHidden(how) : rules.setUnknown(how);
            menu.show(row.kind === "hidden" ? qsTr("Hidden numbers") : qsTr("Not in contacts"), [
                {
                    icon: "call",
                    name: qsTr("Ring"),
                    act: () => set("ring")
                },
                {
                    icon: "quiet",
                    name: qsTr("No sound"),
                    act: () => set("quiet")
                },
                {
                    icon: "block",
                    name: qsTr("Block"),
                    act: () => set("block")
                }
            ]);
            return;
        }
        menu.show(row.value, [
            {
                icon: "delete",
                name: qsTr("Unblock"),
                act: () => remove(row)
            }
        ]);
    }

    function remove(row) {
        if (row.kind === "range")
            rules.unblockRange(row.value);
        else if (row.kind === "number")
            rules.unblock(row.value);
    }

    function add(purpose) {
        desk.page("NumberDialog.qml", {
            purpose: purpose
        });
    }

    keyed: event => {
        const row = list.activeFocus ? rows[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Down:
            if (row)
                return false;
            list.currentIndex = 0;
            list.currentItem.forceActiveFocus();
            return true;
        case Qt.Key_N:
            add("block");
            return true;
        case Qt.Key_R:
            add("range");
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (!row || row.section !== "blocked")
                return false;
            remove(row);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Blocked callers")
    }
    SilicaListView {
        id: list

        objectName: "rules"
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true
        model: page.rows
        currentIndex: -1
        section.property: "section"
        section.delegate: ListHeading {
            required property string section

            u: page.u
            text: section === "rules" ? qsTr("Callers you do not know") : qsTr("Blocked")
        }
        delegate: ListRow {
            id: row

            required property var modelData
            readonly property string who: modelData.kind === "number" ? page.desk.nameOf(modelData.value) : ""

            width: list.width
            u: page.u
            lead: 56
            title: modelData.kind === "hidden" ? qsTr("Hidden numbers") : modelData.kind === "unknown" ? qsTr("Not in contacts") : modelData.kind === "range" ? qsTr("Starts with %1").arg(modelData.value) : who || Phone.format(modelData.value)
            detail: modelData.kind === "hidden" ? qsTr("Callers who hide their number") : modelData.kind === "unknown" ? qsTr("Everyone not in your contacts") : modelData.kind === "range" ? qsTr("Not your contacts") : who ? Phone.format(modelData.value) : ""
            trailing: modelData.section === "rules" ? page.howName(modelData.value) : ""
            trailingColor: Look.accent
            onClicked: page.open(modelData)
            onMenuRequested: page.open(modelData)

            SableIcon {
                x: 18 * row.u
                y: (row.contentHeight - height) / 2
                name: row.modelData.section === "blocked" ? "block" : row.modelData.value === "block" ? "block" : row.modelData.value === "quiet" ? "quiet" : "call"
                size: 24 * row.u
            }
        }
        footer: Text {
            x: 16 * page.u
            width: list.width - 2 * x
            topPadding: 12 * page.u
            bottomPadding: topPadding
            wrapMode: Text.Wrap
            text: qsTr("Blocked calls stay in your calls, marked Blocked. For a day after an emergency call, everyone but the numbers listed here can reach you.")
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * page.u
        }

        VerticalScrollDecorator {}
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "block",
                icon: "add",
                name: qsTr("Number")
            },
            {
                id: "range",
                icon: "numbers",
                name: qsTr("Range")
            }
        ]
        onPicked: id => page.add(id)
    }
}
