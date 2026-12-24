import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import "Look.js" as Look

// A black page in design units, with a menu at its right edge. A page sets
// `keyed` to a function that takes a key nothing else on it took, and `steps`
// if the trackpad is to move what the arrow keys do; a SilicaListView sees to
// that itself, and a page of text scrolls.
Page {
    id: page

    readonly property real u: width / 412
    property var keyed: null
    property bool steps: false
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
    M.TrackpadSteps {
        active: page.steps && page.status === PageStatus.Active
    }
    SideMenu {
        id: sideMenu

        u: page.u
    }
}
