import QtQuick
import Sailfish.Silica
import Sailfish.Silica.private

// Silica's TextSwitch as a SableOS row: the words, and the switch at the end.
SilicaMouseArea {
    id: root

    property alias text: label.text
    property alias description: desc.text
    property alias _label: label
    property bool checked
    property bool automaticCheck: true
    property real leftMargin: Theme.horizontalPageMargin
    property real rightMargin: Theme.horizontalPageMargin
    property real _rightPadding
    property bool down: pressed && containsMouse && !DragFilter.canceled
    property bool busy
    // Silica's ButtonGroup knows its switches by this.
    property int __silica_textswitch

    width: parent ? parent.width : Screen.width
    implicitHeight: Math.max(Theme.itemSizeSmall, words.height + 2 * Theme.paddingMedium)
    highlighted: down || pressTimer.running
    onPressed: mouse => {
        root.DragFilter.begin(mouse.x, mouse.y);
        pressTimer.restart();
    }
    onCanceled: {
        root.DragFilter.end();
        pressTimer.stop();
    }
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
        id: words

        x: root.leftMargin
        width: toggle.x - x - Theme.paddingMedium
        y: (root.height - height) / 2
        opacity: root.enabled ? 1 : Theme.opacityLow

        Label {
            id: label

            width: parent.width
            wrapMode: Text.Wrap
        }
        Label {
            id: desc

            width: parent.width
            visible: text !== ""
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fontSizeExtraSmall
            color: root.highlighted ? root.palette.secondaryHighlightColor : root.palette.secondaryColor
        }
    }
    SableToggle {
        id: toggle

        x: root.width - root.rightMargin - root._rightPadding - width
        y: (root.height - height) / 2
        on: root.checked
        busy: root.busy
        down: root.highlighted
        accent: root.palette.highlightColor
        opacity: root.enabled ? 1 : Theme.opacityLow
    }
    Timer {
        id: pressTimer

        interval: Theme.minimumPressHighlightTime
    }
}
