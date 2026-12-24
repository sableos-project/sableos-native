import QtQuick
import Sailfish.Silica
import Sailfish.Silica.private

// Silica's Slider: a line, the accent up to a round handle.
SliderBase {
    id: slider

    property color backgroundGlowColor: "transparent"
    readonly property real _line: Math.max(3, Math.round(Theme.paddingSmall * 0.6))

    _highlightPadding: highlight.width / 2
    _highlightItem: highlight
    _backgroundItem: background
    _progressBarItem: progressBar

    Item {
        id: background

        x: slider.leftMargin
        y: slider._extraPadding + slider._backgroundTopPadding
        width: slider._grooveWidth
        height: Theme.itemSizeExtraSmall / 2

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: slider._line
            radius: height / 2
            color: slider.backgroundColor
            opacity: 0.5
        }
    }
    Item {
        id: progressBar

        x: background.x
        anchors.verticalCenter: background.verticalCenter
        width: slider._progressBarWidth
        height: highlight.height
        visible: slider.sliderValue > slider.minimumValue

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - (slider.handleVisible ? parent.height / 2 : 0)
            height: slider._line
            radius: height / 2
            color: slider.highlightColor
        }
    }
    Rectangle {
        id: highlight

        objectName: "sableHandle"
        x: slider._highlightX
        width: Math.round(Theme.itemSizeExtraSmall * 0.42)
        height: width
        radius: width / 2
        anchors.verticalCenter: background.verticalCenter
        visible: slider.handleVisible
        color: slider.highlighted ? slider.highlightColor : slider.color
    }
}
