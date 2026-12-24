pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Shipwright.Reef 1.0
import "ui"

// How apps update and where they come from.
SablePage {
    id: page

    readonly property var rows: [
        {
            heading: qsTr("Updates")
        },
        {
            key: "autoUpdate",
            title: qsTr("Update apps by themselves"),
            detail: qsTr("On Wi-Fi, with enough battery")
        },
        {
            key: "updateOnMetered",
            title: qsTr("Also on mobile data"),
            detail: qsTr("Updates can use a lot of it")
        },
        {
            key: "",
            title: qsTr("Refresh when the Store opens"),
            detail: qsTr("Looks for new apps each time")
        },
        {
            heading: qsTr("Apps from")
        },
        {
            key: "flathub",
            title: qsTr("Flathub"),
            detail: qsTr("Linux apps made to fit a phone")
        },
        {
            key: "fdroid",
            title: qsTr("F-Droid"),
            detail: qsTr("Free Android apps")
        },
        {
            key: "antiFeatures",
            title: qsTr("Android apps with drawbacks"),
            detail: qsTr("Those F-Droid flags for ads, tracking and such")
        }
    ]

    function isOn(key) {
        void Reef.revision;
        return key === "" ? Reef.refreshOnStart : Reef.handlerSetting(key);
    }

    function turn(key, on) {
        if (key === "")
            Reef.refreshOnStart = on;
        else
            Reef.setHandlerSetting(key, on);
    }

    function toRow(index, by) {
        let i = Math.max(1, Math.min(index, rows.length - 1));
        if (rows[i].heading !== undefined)
            i += by;
        list.currentIndex = i;
        list.positionViewAtIndex(i === 1 ? 0 : i, ListView.Contain);
        list.currentItem.item.forceActiveFocus();
    }

    objectName: "storeSettings"
    keyed: event => {
        if (event.key === Qt.Key_Down)
            toRow(list.currentIndex + 1, 1);
        else if (event.key === Qt.Key_Up)
            toRow(list.currentIndex - 1, -1);
        else
            return false;
        return true;
    }
    onStatusChanged: if (status === PageStatus.Active)
        toRow(list.currentIndex, 1)

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("Store settings")
    }
    ListView {
        id: list

        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.rows
        keyNavigationEnabled: false
        highlightMoveDuration: 80

        delegate: Loader {
            id: slot

            required property var modelData
            required property int index

            width: list.width
            sourceComponent: modelData.heading !== undefined ? headingRow : switchRow

            Component {
                id: headingRow

                ListHeading {
                    width: list.width
                    u: page.u
                    text: slot.modelData.heading
                }
            }
            Component {
                id: switchRow

                ToggleRow {
                    objectName: "set-" + slot.modelData.key
                    width: list.width
                    u: page.u
                    title: slot.modelData.title
                    detail: slot.modelData.detail
                    on: page.isOn(slot.modelData.key)
                    onToggled: on => page.turn(slot.modelData.key, on)
                    onActiveFocusChanged: if (activeFocus)
                        list.currentIndex = slot.index
                }
            }
        }

        VerticalScrollDecorator {}
    }
}
