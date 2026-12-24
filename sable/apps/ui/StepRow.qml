import QtQuick
import "Printed.js" as Printed

// A row with a value that Left and Right change, digits type and Enter picks
// from a longer choice.
ListRow {
    id: row

    property string value
    // The digits typed so far.
    property string digits
    // How many make a whole value; none are taken with 0.
    property int wanted: 0

    signal stepped(int by)
    signal typed(string digits)

    contentHeight: 48 * u
    trailing: digits !== "" ? digits + "_" : lit ? "\u2039  " + value + "  \u203A" : value
    onActiveFocusChanged: digits = ""

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            digits = "";
            stepped(event.key === Qt.Key_Left ? -1 : 1);
            event.accepted = true;
        } else if (wanted > 0 && !event.isAutoRepeat && Printed.digit(event.text) !== "") {
            const now = digits + Printed.digit(event.text);
            digits = now.length < wanted ? now : "";
            if (now.length === wanted)
                typed(now);
            else
                forget.restart();
            event.accepted = true;
        }
    }

    Timer {
        id: forget

        interval: 2500
        onTriggered: row.digits = ""
    }
}
