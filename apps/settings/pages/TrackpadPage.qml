pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../SettingsLogic.js" as Logic

Page {
    id: page

    // Keys that feel touch have no press of their own to click a pointer
    // with, so they only scroll and navigate.
    readonly property bool gesture: Power.hasTouchKeys || Settings.trackpadMode === "gesture"

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        trackpadSelects: true

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: Power.hasTouchKeys ? qsTr("Swipes on the keys") : qsTr("Trackpad")
            }
            Label {
                objectName: "touchKeysHelp"
                visible: Power.hasTouchKeys
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                bottomPadding: Theme.paddingLarge
                wrapMode: Text.Wrap
                color: Theme.secondaryHighlightColor
                font.pixelSize: Theme.fontSizeSmall
                text: qsTr("Slide a finger over the keys to scroll or to move the selection.\n\nWhile you type, swipe up quickly to take the word above your finger, swipe left quickly to delete the last word, or slide slowly to move the cursor.")
            }
            Repeater {
                model: Power.hasTouchKeys ? [] : Logic.trackpadModes

                TextSwitch {
                    required property var modelData

                    objectName: "trackpadMode-" + modelData.id
                    automaticCheck: false
                    checked: Settings.trackpadMode === modelData.id
                    text: modelData.title
                    description: modelData.description
                    onClicked: Settings.trackpadMode = modelData.id
                }
            }
            Slider {
                objectName: "trackpadSpeed"
                width: parent.width
                label: qsTr("Speed")
                minimumValue: 1
                maximumValue: 5
                stepSize: 1
                value: Settings.trackpadSpeed
                valueText: value <= 2 ? qsTr("Slower") : value >= 4 ? qsTr("Faster") : qsTr("Normal")
                // Five steps: each one takes effect as the slider reaches it.
                onValueChanged: if (value !== Settings.trackpadSpeed)
                    Settings.trackpadSpeed = value
            }
            SectionHeader {
                visible: naturalScroll.visible
                text: qsTr("Scrolling")
            }
            TextSwitch {
                id: naturalScroll

                objectName: "trackpadNaturalScroll"
                visible: page.gesture
                automaticCheck: false
                checked: Settings.trackpadNaturalScroll
                text: qsTr("Natural scrolling")
                description: checked ? qsTr("The page moves with your finger, as on the screen.") : qsTr("The page moves the other way, as on a BlackBerry: swipe down to go down.")
                onClicked: Settings.trackpadNaturalScroll = !Settings.trackpadNaturalScroll
            }
            TextSwitch {
                objectName: "trackpadAndroidArrows"
                visible: page.gesture
                automaticCheck: false
                checked: Settings.trackpadAndroidArrows
                text: qsTr("Arrow keys in Android apps")
                description: Power.hasTouchKeys ? qsTr("Swipes move from item to item and Enter opens it, as a remote does. Off, swipes scroll") : qsTr("Swipes move from item to item and a click opens it, as a remote does. Off, swipes scroll")
                onClicked: Settings.trackpadAndroidArrows = !Settings.trackpadAndroidArrows
            }
        }

        VerticalScrollDecorator {}
    }
}
