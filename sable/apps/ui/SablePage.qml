import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A black page in design units, with a menu at its right edge. A page sets
// `keyed` to a function that takes a key nothing else on it took.
Page {
    id: page

    readonly property real u: width / 412
    property var keyed: null
    readonly property alias menu: sideMenu

    allowedOrientations: Orientation.All
    // Back is the bar under the app, or the key; the arrow would lie over
    // the title.
    showNavigationIndicator: false
    Keys.forwardTo: [keys]

    Rectangle {
        anchors.fill: parent
        color: Look.black
    }
    Item {
        id: keys

        Keys.onPressed: event => {
            if (!sideMenu.open && page.keyed && page.keyed(event))
                event.accepted = true;
        }
    }
    SideMenu {
        id: sideMenu

        u: page.u
    }
}
