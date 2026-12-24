pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// The apps that Focus mode pauses, or that Student mode allows. Typing finds
// one, Enter chooses it or no longer.
SablePage {
    id: page

    property var app
    property string mode // "focus" or "student"
    readonly property string list: mode === "focus" ? "apps" : "allowed"
    readonly property var chosen: (mode === "focus" ? app.focusMode : app.student)[list]
    readonly property var rows: app.apps.filter(a => {
        const name = a.name.toLowerCase(), words = search.text.toLowerCase();
        return name.startsWith(words) || name.split(" ").some(w => w.startsWith(words));
    })

    objectName: "choosePage"

    function turn(id) {
        const next = {
            [list]: chosen.includes(id) ? chosen.filter(other => other !== id) : chosen.concat([id])
        };
        if (mode === "focus")
            app.setModes(Object.assign({}, app.focusMode, next), app.student);
        else
            app.setModes(app.focusMode, Object.assign({}, app.student, next));
    }
    function focusRow(index) {
        view.currentIndex = index;
        view.forceActiveFocus();
        if (view.currentItem)
            view.currentItem.forceActiveFocus();
    }

    onStatusChanged: if (status === PageStatus.Active && rows.length > 0)
        focusRow(0)

    keyed: event => {
        if (/^[a-z0-9]$/i.test(event.text) && !(event.modifiers & Qt.ControlModifier)) {
            search.start(event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.mode === "focus" ? qsTr("Apps to pause") : qsTr("Allowed apps")
        note: String(page.chosen.length)
    }
    SearchBar {
        id: search

        anchors.top: title.bottom
        width: parent.width
        u: page.u
        prompt: qsTr("Find an app")
        onEntered: if (page.rows.length > 0)
            page.focusRow(0)
        onClosed: if (page.rows.length > 0)
            page.focusRow(0)
    }
    SilicaListView {
        id: view

        objectName: "choices"
        anchors {
            top: search.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        // By number: a choice must not build the rows anew under the focus.
        model: page.rows.length
        delegate: ToggleRow {
            id: row

            required property int index
            readonly property var entry: page.rows[index] || ({
                    id: "",
                    name: ""
                })

            objectName: "choice"
            width: view.width
            contentHeight: 48 * u
            u: page.u
            title: entry.name
            on: page.chosen.includes(entry.id)
            onToggled: page.turn(entry.id)
        }
    }
}
