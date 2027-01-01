pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../SettingsLogic.js" as Logic

// What the keys of a phone with a Fn key and two side keys do, pressed and held.
Page {
    id: page

    readonly property var apps: (Apps.getAllAppIds() || []).map(id => Apps.getApp(id)).filter(a => a && a.name).sort((a, b) => a.name.localeCompare(b.name))

    function nameOf(appId) {
        const app = apps.find(a => a.id === appId);
        return app ? app.name : appId;
    }

    // Every action, then the apps, for the setting called `setting`.
    component ActionPicker: Page {
        id: picker

        property string setting
        property string title
        readonly property var choices: Logic.keyActions.concat(page.apps.map(a => ({
                    id: "app:" + a.id,
                    title: qsTr("Open %1").arg(a.name)
                })))

        objectName: "keyActionPicker"

        SilicaListView {
            anchors.fill: parent
            header: PageHeader {
                title: picker.title
            }
            model: picker.choices
            delegate: ListItem {
                id: choice

                required property var modelData
                readonly property bool chosen: Settings[picker.setting] === modelData.id

                objectName: "keyAction-" + modelData.id
                contentHeight: Theme.itemSizeSmall
                onClicked: {
                    Settings[picker.setting] = modelData.id;
                    pageStack.pop(page);
                }

                Label {
                    x: Theme.horizontalPageMargin
                    width: parent.width - 2 * Theme.horizontalPageMargin
                    anchors.verticalCenter: parent.verticalCenter
                    text: choice.modelData.title
                    truncationMode: TruncationMode.Fade
                    color: choice.highlighted || choice.chosen ? Theme.highlightColor : Theme.primaryColor
                }
            }
            VerticalScrollDecorator {}
        }
    }

    Component {
        id: actionPicker

        ActionPicker {}
    }

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        trackpadSelects: true

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: qsTr("Fn and side keys")
            }
            Repeater {
                model: Logic.keys

                Column {
                    id: key

                    required property var modelData

                    width: column.width

                    SectionHeader {
                        text: key.modelData.title
                    }
                    Repeater {
                        model: [
                            {
                                setting: key.modelData.press,
                                label: key.modelData.id === "fn" ? qsTr("Tap on Home") : qsTr("Press")
                            },
                            {
                                setting: key.modelData.hold,
                                label: qsTr("Press and hold")
                            }
                        ].filter(item => key.modelData.id !== "fn" || item.setting === key.modelData.press)

                        ValueButton {
                            id: button

                            required property var modelData

                            objectName: modelData.setting + "Button"
                            width: key.width
                            label: modelData.label
                            value: Logic.keyActionTitle(Settings[modelData.setting], page.nameOf)
                            onClicked: pageStack.push(actionPicker, {
                                setting: button.modelData.setting,
                                title: key.modelData.title + " · " + button.modelData.label
                            })
                        }
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }
}
