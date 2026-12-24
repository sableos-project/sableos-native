pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0

Page {
    id: page

    // What the phone's LED can show, by the shell; none without one.
    readonly property var able: String(Settings.get("led/colours", "")).split(",").filter(c => c)
    readonly property bool hasLight: able.length > 0
    readonly property bool hasRed: able.indexOf("red") >= 0
    readonly property var colours: [
        {
            id: "off",
            name: qsTr("Off")
        },
        {
            id: "red",
            name: qsTr("Red")
        },
        {
            id: "yellow",
            name: qsTr("Yellow")
        },
        {
            id: "green",
            name: qsTr("Green")
        },
        {
            id: "cyan",
            name: qsTr("Cyan")
        },
        {
            id: "blue",
            name: qsTr("Blue")
        },
        {
            id: "purple",
            name: qsTr("Purple")
        },
        {
            id: "white",
            name: qsTr("White")
        }
    ].filter(c => c.id === "off" || able.indexOf(c.id) >= 0)
    readonly property var lights: [
        {
            key: "call",
            name: qsTr("Missed calls"),
            colour: "blue"
        },
        {
            key: "message",
            name: qsTr("Text messages"),
            colour: "green"
        },
        {
            key: "email",
            name: qsTr("Email"),
            colour: "green"
        },
        {
            key: "other",
            name: qsTr("Other notifications"),
            colour: "green"
        },
        {
            key: "low",
            name: qsTr("Low battery"),
            colour: page.hasRed ? "red" : "cyan"
        },
        {
            key: "charging",
            name: qsTr("Charging"),
            colour: page.hasRed ? "yellow" : "cyan"
        }
    ]

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        trackpadSelects: true

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: qsTr("Notifications")
            }
            TextSwitch {
                objectName: "dndSwitch"
                text: qsTr("Do not disturb")
                description: qsTr("Silences notifications and calls")
                automaticCheck: false
                checked: Settings.dndEnabled
                onClicked: {
                    Settings.dndEnabled = !checked;
                    Audio.setDoNotDisturb(Settings.dndEnabled);
                }
            }
            TextSwitch {
                objectName: "lockScreenSwitch"
                text: qsTr("Show on lock screen")
                description: qsTr("Shows notifications while the device is locked")
                automaticCheck: false
                checked: Settings.showNotificationsOnLockScreen
                onClicked: Settings.showNotificationsOnLockScreen = !checked
            }
            ValueButton {
                objectName: "soundButton"
                label: qsTr("Notification sound")
                value: Settings.formatSoundName(Settings.notificationSound)
                onClicked: pageStack.push(Qt.resolvedUrl("SoundPickerPage.qml"), {
                    soundType: "notification"
                })
            }

            // SableOS: the shell's status_led.rs reads these as the screen goes off.
            SectionHeader {
                text: qsTr("Notification light")
                visible: page.hasLight
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * Theme.horizontalPageMargin
                bottomPadding: Theme.paddingMedium
                visible: page.hasLight
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: qsTr("Lights while the screen is off. With several waiting, the first in this list shows.")
            }
            Repeater {
                model: page.hasLight ? page.lights : []

                ComboBox {
                    id: light

                    required property var modelData

                    objectName: "light-" + modelData.key
                    width: parent.width
                    label: modelData.name
                    Binding on currentIndex {
                        value: Math.max(0, page.colours.findIndex(c => c.id === Settings.get("led/" + light.modelData.key, light.modelData.colour)))
                    }
                    menu: ContextMenu {
                        Repeater {
                            model: page.colours

                            MenuItem {
                                required property var modelData

                                text: modelData.name
                                onClicked: Settings.set("led/" + light.modelData.key, modelData.id)
                            }
                        }
                    }
                }
            }

            SectionHeader {
                text: qsTr("Apps")
                visible: apps.count > 0
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * Theme.horizontalPageMargin
                bottomPadding: Theme.paddingMedium
                visible: apps.count > 0
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: qsTr("Switch an app off to hide its notifications")
            }
            Repeater {
                id: apps

                objectName: "appSwitches"
                model: SettingsController.notificationApps || []

                TextSwitch {
                    required property var modelData

                    objectName: "notify-" + modelData.id
                    text: modelData.name
                    automaticCheck: false
                    checked: modelData.enabled
                    onClicked: SettingsController.setNotificationEnabled(modelData.id, !checked)
                }
            }
        }

        VerticalScrollDecorator {}
    }
}
