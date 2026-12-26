import QtQuick
import Sailfish.Silica
import "Look.js" as Look

// Behind a panel at an edge of the screen: plain, with a line where the page
// goes on.
SilicaItem {
    id: root

    property int position: Dock.Bottom

    Rectangle {
        anchors.fill: parent
        color: Look.raised
    }
    Rectangle {
        readonly property bool across: root.position === Dock.Top || root.position === Dock.Bottom

        x: root.position === Dock.Left ? parent.width - width : 0
        y: root.position === Dock.Top ? parent.height - height : 0
        width: across ? parent.width : 1
        height: across ? 1 : parent.height
        color: Look.line
    }
}
