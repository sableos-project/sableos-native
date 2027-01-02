import QtQuick
import Marathon.Silica 1.0 as M
import "Look.js" as Look

// A row that is on or off; Enter or a tap turns it. With `opens` they open
// what the row is about instead, and the switch or Space turns it.
ListRow {
    id: row

    property bool on: false
    property bool opens: false

    signal toggled(bool on)
    signal opened

    tail: 68
    onClicked: opens ? opened() : toggled(!on)
    Keys.onSpacePressed: event => {
        event.accepted = M.InputPolicy.activationAllowed(event, row, row.Window.activeFocusItem) && M.InputPolicy.plain(event);
        if (event.accepted)
            toggled(!on);
    }
    Accessible.role: Accessible.CheckBox
    Accessible.checkable: true
    Accessible.checked: on

    Rectangle {
        objectName: "switch"
        anchors {
            right: parent.right
            rightMargin: 16 * row.u
        }
        y: (row.contentHeight - height) / 2
        width: 44 * row.u
        height: 24 * row.u
        radius: height / 2
        color: row.on ? Look.accent : Look.black
        border.width: row.on ? 0 : Math.max(1, 1.5 * row.u)
        border.color: Look.muted

        MouseArea {
            anchors.fill: parent
            anchors.margins: -10 * row.u
            enabled: row.opens
            onClicked: row.toggled(!row.on)
        }

        Rectangle {
            x: row.on ? parent.width - width - 4 * row.u : 4 * row.u
            anchors.verticalCenter: parent.verticalCenter
            width: 16 * row.u
            height: width
            radius: width / 2
            color: row.on ? Look.black : Look.muted

            Behavior on x {
                NumberAnimation {
                    duration: 120
                }
            }
        }
    }
}
