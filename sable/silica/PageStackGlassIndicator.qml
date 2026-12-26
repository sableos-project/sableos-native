import QtQuick
import Sailfish.Silica
import Sailfish.Silica.private

// The page's way back, or forward: an arrow in place of a dot of light. Its
// place is centred on the edge of the screen, so the arrow lies in the half
// that shows.
SilicaItem {
    id: root

    // The forward one's place says whether one can go forward.
    property int direction: parent && parent.canNavigateForward !== undefined && parent.backNavigation === undefined ? 1 : -1
    property color color: palette.primaryColor
    readonly property real size: Theme.itemSizeExtraSmall * 0.32
    readonly property real stroke: Math.max(2, Math.round(size / 9))

    readonly property bool level: {
        const page = typeof pageStack !== "undefined" && pageStack ? pageStack.currentPage : null;
        return !!page && page.isPortrait && !page.hasOwnProperty("__silica_dialog");
    }

    objectName: "sableArrow"
    anchors.centerIn: parent
    width: Theme.itemSizeSmall
    height: Theme.itemSizeSmall

    Item {
        x: root.width / 2 + (root.direction < 0 ? Theme.horizontalPageMargin : -Theme.horizontalPageMargin - width)
        // Level with the title: its row is not as high as Silica's
        // (PageHeader.qml), but a dialog's is (DialogHeader).
        y: (root.height - height) / 2 - (root.level ? (Theme.itemSizeLarge - Theme.itemSizeSmall) / 2 : 0)
        width: root.size
        height: root.size
        rotation: root.direction < 0 ? 0 : 180

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: root.stroke
            radius: height / 2
            color: root.color
            antialiasing: true
        }
        Repeater {
            model: [-45, 45]

            Rectangle {
                required property int modelData

                anchors.verticalCenter: parent.verticalCenter
                width: root.size * 0.68
                height: root.stroke
                radius: height / 2
                color: root.color
                antialiasing: true
                transform: Rotation {
                    origin.x: root.stroke / 2
                    origin.y: root.stroke / 2
                    angle: modelData
                }
            }
        }
    }
}
