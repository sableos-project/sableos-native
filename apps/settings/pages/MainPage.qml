pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import ".."

Page {
    id: page

    property var app
    property string query: ""
    readonly property var results: overview.present(Logic.search(query))
    readonly property bool searching: query.trim() !== ""
    function open(entry) {
        if (entry.app)
            Navigation.launchApp(entry.app);
        else
            page.app.openPage(entry.page);
    }

    function setDoNotDisturb(on) {
        Settings.dndEnabled = on;
        Audio.setDoNotDisturb(on);
    }

    Overview {
        id: overview
    }

    component EntryItem: ListItem {
        id: item

        required property var modelData
        readonly property string value: overview.summary(modelData.page)

        objectName: "entry-" + (modelData.page || modelData.app)
        contentHeight: Theme.itemSizeMedium
        Accessible.name: value !== "" ? modelData.title + ", " + value : modelData.title
        onClicked: page.open(modelData)

        Icon {
            id: icon

            x: Theme.horizontalPageMargin
            anchors.verticalCenter: parent.verticalCenter
            source: item.modelData.icon
            color: item.highlighted ? Theme.highlightColor : Theme.primaryColor
        }
        Column {
            anchors {
                left: icon.right
                leftMargin: Theme.paddingLarge
                right: parent.right
                rightMargin: Theme.horizontalPageMargin
                verticalCenter: parent.verticalCenter
            }

            Label {
                width: parent.width
                text: item.modelData.title
                truncationMode: TruncationMode.Fade
                color: item.highlighted ? Theme.highlightColor : Theme.primaryColor
            }
            Label {
                width: parent.width
                visible: text !== ""
                text: item.modelData.section !== undefined ? item.modelData.section : item.value
                font.pixelSize: Theme.fontSizeExtraSmall
                truncationMode: TruncationMode.Fade
                color: item.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
            }
        }
    }

    // Page children can't hold focus: the flickable takes it so typing reaches the search.
    onStatusChanged: if (status === PageStatus.Active && !searchField.activeFocus)
        flickable.forceActiveFocus()

    SilicaFlickable {
        id: flickable

        objectName: "mainFlickable"
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        focus: true
        trackpadSelects: true
        Keys.onPressed: function (event) {
            if (event.key === Qt.Key_Escape && page.searching) {
                searchField.text = "";
                flickable.forceActiveFocus();
            } else if (!searchField.activeFocus && event.text.trim().length === 1 && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
                searchField.forceActiveFocus();
                searchField.text += event.text;
            } else {
                return;
            }
            event.accepted = true;
        }

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: qsTr("Settings")
            }
            SearchField {
                id: searchField

                objectName: "searchField"
                width: parent.width
                placeholderText: qsTr("Search settings")
                onTextChanged: page.query = text
                EnterKey.iconSource: "image://theme/icon-m-enter-accept"
                EnterKey.onClicked: {
                    if (page.results.length > 0)
                        page.open(page.results[0]);
                    focus = false;
                }
            }

            Repeater {
                objectName: "results"
                model: page.results

                EntryItem {}
            }

            Column {
                width: parent.width
                visible: !page.searching

                TextSwitch {
                    objectName: "airplaneSwitch"
                    text: qsTr("Airplane mode")
                    description: Modem.available ? qsTr("Turns off Wi-Fi, Bluetooth and mobile network") : qsTr("Turns off Wi-Fi and Bluetooth")
                    automaticCheck: false
                    checked: Network.airplaneModeEnabled
                    onClicked: Network.setAirplaneMode(!checked)
                }
                TextSwitch {
                    objectName: "dndSwitch"
                    text: qsTr("Do not disturb")
                    description: qsTr("Silences notifications and calls")
                    automaticCheck: false
                    checked: Settings.dndEnabled
                    onClicked: page.setDoNotDisturb(!checked)
                }

                Repeater {
                    model: Logic.sections

                    Column {
                        id: section

                        required property var modelData

                        width: parent.width

                        SectionHeader {
                            text: section.modelData.title
                        }
                        Repeater {
                            model: overview.present(section.modelData.entries)

                            EntryItem {}
                        }
                    }
                }
            }
        }

        ViewPlaceholder {
            objectName: "noResults"
            // Under the search field: centring in the window put it over the
            // field once the keyboard shrank the page.
            y: searchField.y + searchField.height + Theme.paddingLarge * 2
            enabled: page.searching && page.results.length === 0
            text: qsTr("No matching settings")
            hintText: qsTr("Try another word, like Wi-Fi, volume or PIN")
        }

        VerticalScrollDecorator {}
    }
}
