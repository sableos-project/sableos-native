import QtQuick
import Sailfish.Silica

// Silica's ValueButton, and ComboBox on it, as a SableOS row: the words, and
// what is chosen at the end in the accent. A long value goes under the name.
BackgroundItem {
    id: root

    property alias label: titleText.text
    property alias value: valueText.text
    property string description
    property alias labelColor: titleText.color
    property alias valueColor: valueText.color
    property color descriptionColor: down ? palette.secondaryHighlightColor : palette.secondaryColor
    property real labelMargin: leftMargin
    property real minimumContentHeight: Theme.itemSizeSmall
    property real leftMargin: Theme.horizontalPageMargin
    property real rightMargin: Theme.horizontalPageMargin
    property int _duration: 200
    readonly property real _room: width - labelMargin - rightMargin
    readonly property bool _below: titleText.text !== "" && titleText.implicitWidth + valueText.implicitWidth + Theme.paddingLarge > _room

    width: parent ? parent.width : 0
    height: contentItem.height
    contentHeight: visible ? Math.max(column.height + 2 * Theme.paddingMedium, minimumContentHeight) : 0
    opacity: enabled ? 1 : Theme.opacityLow

    Column {
        id: column

        x: root.labelMargin
        width: root._room
        anchors.verticalCenter: parent.verticalCenter

        Item {
            width: parent.width
            height: root._below ? titleText.height + valueText.height : Math.max(titleText.height, valueText.height)

            Label {
                id: titleText

                width: root._below ? parent.width : implicitWidth
                height: text !== "" ? implicitHeight : 0
                color: root.down ? palette.highlightColor : palette.primaryColor
                truncationMode: TruncationMode.Fade
            }
            Label {
                id: valueText

                objectName: "sableValue"
                x: root._below || titleText.text === "" ? 0 : parent.width - width
                y: root._below ? titleText.height : 0
                width: Math.min(implicitWidth, parent.width)
                color: palette.highlightColor
                truncationMode: TruncationMode.Fade
            }
        }
        Label {
            width: parent.width
            height: text !== "" ? implicitHeight : 0
            text: root.description
            font.pixelSize: Theme.fontSizeExtraSmall
            color: root.descriptionColor
            wrapMode: Text.Wrap
        }
    }
}
