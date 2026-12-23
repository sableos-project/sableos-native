import QtQuick
import Sailfish.Silica
import Sailfish.Silica.private

// Silica's ProgressBar as a plain line in the accent.
SilicaItem {
    id: root

    property real maximumValue: 1
    property real minimumValue: 0
    property real value: 0
    property real progressValue: Math.max(minimumValue, Math.min(maximumValue, value))
    property bool indeterminate
    property string valueText
    property alias label: labelText.text
    property real leftMargin: Math.round(Screen.width / 8)
    property real rightMargin: Math.round(Screen.width / 8)
    readonly property real barCenterY: groove.y + groove.height / 2
    readonly property real _part: maximumValue > minimumValue ? (progressValue - minimumValue) / (maximumValue - minimumValue) : 0

    implicitHeight: (labelText.visible ? labelText.y + labelText.height : groove.y + groove.height) + Theme.paddingMedium

    Text {
        id: percent

        y: Theme.paddingMedium
        x: Math.max(groove.x, Math.min(groove.x + groove.width - width, groove.x + groove.width * root._part - width / 2))
        visible: text !== ""
        text: root.valueText
        textFormat: Text.PlainText
        color: root.highlighted ? root.palette.highlightColor : root.palette.primaryColor
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSizeLarge
    }
    Rectangle {
        id: groove

        x: root.leftMargin
        y: Theme.paddingMedium + (percent.visible ? percent.height + Theme.paddingSmall : Theme.paddingSmall)
        width: Math.max(0, root.width - root.leftMargin - root.rightMargin)
        height: Math.max(3, Math.round(Theme.paddingSmall * 0.6))
        radius: height / 2
        color: Theme.rgba(root.palette.secondaryColor, 0.35)
        clip: true

        Rectangle {
            id: done

            objectName: "sableProgress"
            property real place: 0

            x: root.indeterminate ? place * (parent.width + width) - width : 0
            width: root.indeterminate ? parent.width / 4 : parent.width * root._part
            height: parent.height
            radius: parent.radius
            color: root.palette.highlightColor

            NumberAnimation on place {
                running: root.indeterminate && root.visible && root.opacity > 0 && Qt.application.active
                loops: Animation.Infinite
                from: 0
                to: 1
                duration: 1500
            }
        }
    }
    Label {
        id: labelText

        anchors.top: groove.bottom
        anchors.topMargin: Theme.paddingMedium
        anchors.horizontalCenter: groove.horizontalCenter
        width: groove.width
        horizontalAlignment: Text.AlignHCenter
        truncationMode: TruncationMode.Fade
        visible: text !== ""
        textFormat: Text.PlainText
        font.pixelSize: Theme.fontSizeSmall
        color: root.highlighted ? root.palette.secondaryHighlightColor : root.palette.secondaryColor
    }
}
