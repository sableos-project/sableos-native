import QtQuick
import Sailfish.Silica
import Sailfish.Silica.private

// Silica's Switch: an icon under SableOS's switch.
SilicaMouseArea {
    id: root

    property bool checked
    property alias iconSource: image.source
    property alias icon: image
    property bool down: pressed && containsMouse && !DragFilter.canceled
    property bool busy
    property bool automaticCheck: true

    width: Math.max(Theme.itemSizeExtraSmall, column.width)
    height: column.height + 2 * Theme.paddingMedium
    highlighted: down
    onPressed: mouse => root.DragFilter.begin(mouse.x, mouse.y)
    onCanceled: root.DragFilter.end()
    onPreventStealingChanged: if (preventStealing)
        root.DragFilter.end()
    onClicked: {
        if (automaticCheck)
            checked = !checked;
    }

    function _indicator(): var {
        return toggle;
    }

    Column {
        id: column

        anchors.centerIn: parent
        spacing: Theme.paddingSmall
        opacity: root.enabled ? 1 : Theme.opacityLow

        SableToggle {
            id: toggle

            anchors.horizontalCenter: parent.horizontalCenter
            on: root.checked
            busy: root.busy
            down: root.down
            accent: root.palette.highlightColor
        }
        Icon {
            id: image

            anchors.horizontalCenter: parent.horizontalCenter
        }
    }
}
