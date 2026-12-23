import QtQuick
import "ui"
import "ui/Look.js" as Look

// A row with a tick, for a list to choose from.
ListRow {
    id: row

    property bool picked: false
    property bool fixed: false

    contentHeight: 50 * u
    lead: 54
    Accessible.role: Accessible.CheckBox
    Accessible.checkable: !fixed
    Accessible.checked: picked

    SableIcon {
        x: 16 * row.u
        y: (row.contentHeight - height) / 2
        name: row.fixed ? "check" : row.picked ? "ticked" : "unticked"
        size: 24 * row.u
        color: row.picked ? Look.accent : Look.muted
    }
}
