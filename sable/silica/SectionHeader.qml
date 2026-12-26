import QtQuick
import Sailfish.Silica
import Sailfish.Silica as S
import "Look.js" as Look

// The words over a group of rows, on a band across the page, as the lists of
// SableOS's own pages have (sable/apps/ui/ListHeading.qml).
Label {
    id: root

    x: Theme.horizontalPageMargin
    width: (parent ? parent.width : S.Screen.width) - 2 * x
    height: Math.round(implicitHeight + Theme.paddingMedium)
    verticalAlignment: Text.AlignVCenter
    horizontalAlignment: Text.AlignLeft
    font.pixelSize: Theme.fontSizeExtraSmall
    font.weight: Font.DemiBold
    truncationMode: TruncationMode.Fade
    color: palette.secondaryColor

    Rectangle {
        objectName: "sableHeading"
        z: -1
        x: -root.x
        width: root.width + 2 * root.x
        height: root.height
        color: Look.heading

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: Look.line
        }
    }
}
