pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A page of settings from a list of what is on it. Each of `rows`:
//
//   id       names the row
//   section  the heading over it, where it differs from the row before
//   icon, title, detail
//   value    what is chosen, at the right
//   on       true or false: a switch, and act(on) turns it
//   act      what a press does; `leaf` for one that opens no page
//   choices  [{ name, detail, on, act }], shown under the row when pressed
//   open     with `on`: a press opens this, and the switch or Space turns it
//   level    a number from `from` (0) to `to` (100): a slider, and set(level)
//            moves it, by `step` (5) with Left and Right; `late` for one that
//            is set only when the finger lets go
//   body     a Component to show in the row's place, bodyHeight units high
//   badge    a SIM's number, in the icon's place
//   menu     what else can be done with it: SideMenu's items
//   note     the detail is a text, as long as it is
//   alert    in red; busy: greyed, and not pressed
SilicaListView {
    id: list

    property real u: 1
    property var rows: []
    // The row whose choices are shown.
    property string opened
    // For rows that come and go by themselves: the focus stays with its row.
    property bool follows: false
    property string _held

    readonly property var shown: {
        const out = [];
        for (const row of rows) {
            out.push(row);
            if (row.choices && row.id === opened)
                for (let i = 0; i < row.choices.length; i++)
                    out.push(Object.assign({
                        id: row.id + "-" + i,
                        section: row.section,
                        choice: true
                    }, row.choices[i]));
        }
        return out;
    }

    signal menuRequested(var row)

    // The row the focus is on; a choice counts as its row.
    readonly property var current: {
        const row = shown[currentIndex] || {};
        return row.choice ? rows.find(r => r.id === opened) || {} : row;
    }

    // Rows are added and taken at the end, so that the view stays where it is.
    function _count() {
        while (places.count > shown.length)
            places.remove(places.count - 1);
        while (places.count < shown.length)
            places.append({
                at: places.count
            });
        if (!follows || _held === "")
            return;
        const now = shown.findIndex(r => r.id === _held);
        if (now < 0 || now === currentIndex)
            return;
        if (activeFocus)
            focusRow(now);
        else
            currentIndex = now;
    }

    function focusRow(index) {
        if (count === 0)
            return;
        currentIndex = Math.max(0, Math.min(index, count - 1));
        positionViewAtIndex(currentIndex, ListView.Contain);
        forceActiveFocus();
        if (currentItem)
            currentItem.forceActiveFocus();
    }

    function press(row, index) {
        currentIndex = index;
        if (row.busy)
            return;
        if (row.choices) {
            opened = opened === row.id ? "" : row.id;
            // Onto what is chosen, or back to the row.
            const now = opened === "" ? 0 : row.choices.findIndex(c => c.on) + 1;
            Qt.callLater(focusRow, index + now);
        } else if (row.choice) {
            const from = opened;
            opened = "";
            row.act();
            Qt.callLater(focusRow, shown.findIndex(r => r.id === from));
        } else if (row.act) {
            row.act(!row.on);
        }
    }

    // Back closes the choices first.
    function back() {
        if (opened === "")
            return false;
        const from = opened;
        opened = "";
        Qt.callLater(focusRow, shown.findIndex(r => r.id === from));
        return true;
    }

    clip: true
    // Their number alone, so that a value that changes leaves the focus be.
    model: ListModel {
        id: places
    }
    onShownChanged: _count()
    Component.onCompleted: _count()
    delegate: FocusScope {
        id: place

        required property int index
        readonly property var row: list.shown[index] || ({})
        readonly property bool heads: !!row.section && (index === 0 || (list.shown[index - 1] || {}).section !== row.section)

        objectName: "row-" + (row.id || "")
        width: list.width
        height: heading.height + body.height
        // For the trackpad's steps (Marathon.Silica's SilicaListView).
        activeFocusOnTab: true
        onActiveFocusChanged: if (activeFocus)
            list._held = row.id || ""

        ListHeading {
            id: heading

            width: parent.width
            height: place.heads ? 26 * u : 0
            visible: place.heads
            u: list.u
            text: place.row.section || ""
        }
        Loader {
            id: body

            y: heading.height
            width: parent.width
            focus: true
            sourceComponent: place.row.body ? custom : place.row.level !== undefined ? slid : place.row.on !== undefined && !place.row.choice ? switched : plain
        }
        Component {
            id: custom

            FocusScope {
                height: place.row.bodyHeight * list.u

                Loader {
                    anchors.fill: parent
                    sourceComponent: place.row.body
                }
            }
        }
        Component {
            id: slid

            SliderRow {
                focus: true
                u: list.u
                icon: place.row.icon || ""
                title: place.row.title || ""
                value: place.row.value || ""
                from: place.row.from || 0
                to: place.row.to || 100
                step: place.row.step || 5
                level: place.row.level || 0
                late: !!place.row.late
                enabled: !place.row.busy
                opacity: enabled ? 1 : 0.5
                onMoved: level => place.row.set(level)
                onMenuRequested: list.menuRequested(place.row)
            }
        }
        Component {
            id: plain

            ListRow {
                focus: true
                contentHeight: wraps ? fits : (place.row.choice ? 42 : place.row.detail ? 54 : 46) * u
                u: list.u
                lead: place.row.choice || icon !== "" || badge !== "" ? 56 : 16
                icon: place.row.icon || ""
                badge: place.row.badge || ""
                iconColor: place.row.alert ? Look.alert : place.row.color || (place.row.lit ? Look.accent : Look.ink)
                title: place.row.title || place.row.name || ""
                detail: place.row.detail || ""
                wraps: !!place.row.note
                opacity: place.row.busy ? 0.5 : 1
                trailing: place.row.value || ""
                trailingColor: place.row.act || place.row.choices ? Look.accent : Look.muted
                mark: place.row.choice ? (place.row.on ? "check" : "") : place.row.choices ? (list.opened === place.row.id ? "up" : "") : place.row.act && !place.row.leaf && !place.row.value ? "next" : ""
                markColor: place.row.choice ? Look.accent : Look.muted
                onClicked: list.press(place.row, place.index)
                onMenuRequested: list.menuRequested(place.row)
            }
        }
        Component {
            id: switched

            ToggleRow {
                focus: true
                contentHeight: (place.row.detail ? 54 : 46) * u
                u: list.u
                icon: place.row.icon || ""
                badge: place.row.badge || ""
                iconColor: place.row.color || Look.ink
                title: place.row.title || ""
                detail: place.row.detail || ""
                opens: !!place.row.open
                onOpened: place.row.open()
                on: place.row.on === true
                enabled: !place.row.busy
                opacity: enabled ? 1 : 0.5
                onToggled: list.press(place.row, place.index)
                onMenuRequested: list.menuRequested(place.row)
            }
        }
    }

    VerticalScrollDecorator {}
}
