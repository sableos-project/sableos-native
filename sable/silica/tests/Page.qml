import QtQuick
import Sailfish.Silica 1.0

ApplicationWindow {
    id: app

    readonly property int depth: pageStack.depth
    property int accepted: 0

    function ask() {
        pageStack.push(dialog, {}, PageStackAction.Immediate);
    }

    readonly property bool ready: depth === 2 && !pageStack.busy

    initialPage: Component {
        Page {}
    }
    Component.onCompleted: pageStack.push(second, {}, PageStackAction.Immediate)

    Component {
        id: second

        Page {
            Rectangle {
                anchors.fill: parent
                color: "black"
            }
            Column {
                width: parent.width

                PageHeader {
                    title: "Notifications"
                }
                SectionHeader {
                    text: "Sound"
                }
                ValueButton {
                    width: parent.width
                    label: "Ringtone"
                    value: "Classic"
                }
                ValueButton {
                    width: parent.width
                    label: "Notification sound"
                    value: "A name that is much too long for what is left of the line"
                }
                DetailItem {
                    label: "Model"
                    value: "Q25"
                }
                TextSwitch {
                    text: "Do not disturb"
                    description: "Silences notifications and calls"
                }
                TextSwitch {
                    text: "Show on lock screen"
                    description: "Shows notifications while the device is locked"
                    checked: true
                }
                TextSwitch {
                    text: "Not to be changed"
                    enabled: false
                    checked: true
                }
                Switch {
                    icon.source: "image://theme/icon-m-wlan"
                    checked: true
                }
                Row {
                    // As a filter chosen, one that is not, and a mark.
                    GlassItem {
                        backgroundColor: palette.backgroundGlowColor
                    }
                    GlassItem {
                        dimmed: true
                    }
                    GlassItem {}
                }
                Slider {
                    width: parent.width
                    label: "Volume"
                    value: 0.6
                }
                ProgressBar {
                    width: parent.width
                    label: "Copying"
                    value: 0.4
                }
            }
        }
    }

    Component {
        id: dialog

        Dialog {
            onAccepted: app.accepted++

            DialogHeader {
                title: "Device name"
                acceptText: "Save"
                cancelText: "Cancel"
            }
        }
    }
}
