pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

Page {
    id: page

    // Keys that feel touch have no press of their own to click a pointer
    // with. Titan 2 capacitive scrolling is opt-in.
    readonly property bool titan2: SettingsController.deviceImageId === "unihertz-titan2"
    readonly property bool gesture: Power.hasTouchKeys ? Settings.trackpadMode === "titan2-scroll" : Settings.trackpadMode === "gesture"

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        trackpadSelects: true

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: page.titan2 || Power.hasTouchKeys ? qsTr("Swipes on the keys") : qsTr("Trackpad")
            }
            ValueButton {
                objectName: "titan2KeyboardEntry"
                visible: page.titan2
                width: parent.width
                label: qsTr("Keyboard settings")
                onClicked: pageStack.push(Qt.resolvedUrl("KeyboardPage.qml"))
            }
            Label {
                objectName: "touchKeysHelp"
                visible: !page.titan2 && Power.hasTouchKeys
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                bottomPadding: Theme.paddingLarge
                wrapMode: Text.Wrap
                color: Theme.secondaryHighlightColor
                font.pixelSize: Theme.fontSizeSmall
                text: qsTr("Typing is isolated from the touch sensor by default. Enable scrolling only after testing physical typing. Swipes never move the pointer or select items.")
            }
            TextSwitch {
                objectName: "touchKeysScroll"
                visible: !page.titan2 && Power.hasTouchKeys
                automaticCheck: false
                checked: Settings.trackpadMode === "titan2-scroll"
                text: qsTr("Scroll on the keyboard")
                description: qsTr("Completed vertical swipes only. No scrolling while typing or on the lock screen.")
                onClicked: Settings.trackpadMode = checked ? "titan2-off" : "titan2-scroll"
            }
            Repeater {
                model: page.titan2 || Power.hasTouchKeys ? [] : Logic.trackpadModes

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
                visible: !page.titan2 && (!Power.hasTouchKeys || page.gesture)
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
                visible: !page.titan2 && page.gesture
                automaticCheck: false
                checked: Settings.trackpadNaturalScroll
                text: qsTr("Natural scrolling")
                description: checked ? qsTr("The page moves with your finger, as on the screen.") : qsTr("The page moves the other way, as on a BlackBerry: swipe down to go down.")
                onClicked: Settings.trackpadNaturalScroll = !Settings.trackpadNaturalScroll
            }
            TextSwitch {
                objectName: "trackpadAndroidArrows"
                visible: !page.titan2 && page.gesture && !Power.hasTouchKeys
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
