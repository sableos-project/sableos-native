import QtQuick
import Sailfish.Silica
import "Look.js" as Look

// A name at the left and what it is at the right; what is too long for the
// line goes under the name.
SilicaItem {
    id: root

    property alias label: labelText.text
    property alias value: valueText.text
    property alias valueFont: valueText.font
    property alias valueTextFormat: valueText.textFormat
    property real leftMargin: Theme.horizontalPageMargin
    property real rightMargin: Theme.horizontalPageMargin
    property int alignment: Qt.AlignLeft
    property bool forceValueBelow
    property alias _valueItem: valueText
    readonly property real _room: width - leftMargin - rightMargin
    readonly property bool _below: forceValueBelow || labelText.implicitWidth + valueText.implicitWidth + Theme.paddingLarge > _room

    signal valueLinkActivated(string link)

    width: parent ? parent.width : 0
    height: Math.max(labelText.height, valueText.y - labelText.y + valueText.height) + 2 * Theme.paddingMedium

    Text {
        id: labelText

        x: root.leftMargin
        y: Theme.paddingMedium
        width: root._below ? root._room : Math.min(implicitWidth, root._room)
        color: root.palette.primaryColor
        font.pixelSize: Theme.fontSizeSmall
        font.family: Theme.fontFamily
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
    }
    Text {
        id: valueText

        x: root._below ? root.leftMargin : root.width - root.rightMargin - width
        y: labelText.y + (root._below ? labelText.height : 0)
        width: root._below ? root._room : Math.min(implicitWidth, root._room)
        color: root.palette.secondaryColor
        linkColor: root.palette.highlightColor
        font.pixelSize: Theme.fontSizeSmall
        font.family: Theme.fontFamily
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        onLinkActivated: link => root.valueLinkActivated(link)
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: Look.line
    }
}
