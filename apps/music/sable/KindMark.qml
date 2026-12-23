import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// "FM" or "ONLINE" in a small box, so one is never taken for the other: FM
// filled, online outlined.
Rectangle {
    id: mark

    property real u: 1
    property string kind // "fm" | "online"
    property bool inverted

    readonly property bool _solid: kind === "fm"

    visible: kind === "fm" || kind === "online"
    width: visible ? word.implicitWidth + 10 * u : 0
    height: 17 * u
    radius: 2 * u
    color: _solid ? (inverted ? Look.ink : Look.accent) : "transparent"
    border.width: _solid ? 0 : Math.max(1, Math.round(u))
    border.color: inverted ? Look.ink : Look.muted

    Text {
        id: word

        anchors.centerIn: parent
        text: mark.kind === "fm" ? qsTr("FM") : qsTr("ONLINE")
        color: mark._solid ? (mark.inverted ? Look.accent : Look.black) : mark.inverted ? Look.ink : Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 11 * mark.u
        font.weight: Font.DemiBold
    }
}
