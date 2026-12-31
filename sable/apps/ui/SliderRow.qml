import QtQuick
import "Look.js" as Look

// A row with a level: dragged on its line, or moved with Left and Right.
ListRow {
    id: row

    property string value
    property real from: 0
    property real to: 100
    property real step: 5
    property real level: 0
    // Told only when the finger lets go.
    property bool late: false
    // Where the finger has it.
    property real held: 0
    readonly property alias dragging: touch.pressed
    readonly property real shown: dragging ? held : level

    signal moved(real level)

    function tell(level) {
        const next = Math.max(from, Math.min(to, Math.round(level)));
        if (next !== Math.round(row.level))
            moved(next);
    }

    contentHeight: 60 * u
    trailing: value
    trailingColor: Look.accent
    // The line's place, under the title.
    detail: " "
    Accessible.role: Accessible.Slider
    Accessible.name: title + ", " + value

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            tell(level + (event.key === Qt.Key_Left ? -step : step));
            event.accepted = true;
        }
    }

    Item {
        id: line

        objectName: "line"
        x: row.lead * row.u
        y: row.contentHeight / 2
        width: row.width - x - 84 * row.u
        height: 26 * row.u

        readonly property real part: row.to > row.from ? Math.max(0, Math.min(1, (row.shown - row.from) / (row.to - row.from))) : 0

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 3 * row.u
            radius: height / 2
            color: Look.outline
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width * line.part
            height: 3 * row.u
            radius: height / 2
            color: Look.accent
        }
        Rectangle {
            x: (parent.width - width) * line.part
            anchors.verticalCenter: parent.verticalCenter
            width: 16 * row.u
            height: width
            radius: width / 2
            color: Look.ink
        }
        MouseArea {
            id: touch

            function at(x) {
                row.held = row.from + (row.to - row.from) * Math.max(0, Math.min(1, (x - 8 * row.u) / (line.width - 16 * row.u)));
                if (!row.late)
                    row.tell(row.held);
            }

            anchors.fill: parent
            anchors.margins: -8 * row.u
            anchors.topMargin: 0
            preventStealing: true
            onPressed: mouse => at(mouse.x - 8 * row.u)
            onPositionChanged: mouse => at(mouse.x - 8 * row.u)
            onReleased: if (row.late)
                row.tell(row.held)
        }
    }
}
