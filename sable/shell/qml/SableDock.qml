pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick

// The bottom of home: the Hub, the sound profile, home, search and the camera in
// one row, under a dot for each page of apps. Takes the place of
// MarathonBottomBar and keeps its interface.
Item {
    id: dock

    property int currentPage: 0
    property int totalPages: 1
    property bool showNotifications: false
    readonly property bool unread: NotificationService.notifications.length > 0

    signal appLaunched(var app)
    // -2 is the Hub, -1 Frames, 0 and up a page of apps.
    signal pageNavigationRequested(int page)
    signal profilesRequested

    height: Constants.bottomBarHeight

    // One of the row: a fifth of the width, all of it to press. The one whose
    // page is on screen carries a line over it.
    component DockButton: MouseArea {
        id: button

        property string iconName
        property string name
        property bool selected: false

        width: dock.width / 5
        height: buttons.height
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.selected: selected
        Accessible.onPressAction: button.clicked(null)

        Rectangle {
            x: SableLook.dp(8)
            width: parent.width - 2 * x
            height: SableLook.dp(3)
            visible: button.selected
            color: SableLook.accent
        }
        GlyphIcon {
            anchors.centerIn: parent
            name: button.iconName
            size: SableLook.dp(32)
            color: button.pressed ? SableLook.accent : SableLook.ink
        }
    }

    Rectangle {
        objectName: "dockPlane"
        anchors.fill: parent
        color: SableLook.black
    }

    // A dot for each page of apps.
    Row {
        id: marks

        objectName: "dockMarks"
        anchors.horizontalCenter: parent.horizontalCenter
        height: SableLook.dp(14)

        Repeater {
            model: Math.max(1, dock.totalPages)

            MouseArea {
                id: mark

                required property int index
                readonly property bool selected: dock.currentPage === index

                objectName: "dockApps" + index
                width: SableLook.dp(30)
                height: marks.height
                Accessible.role: Accessible.PageTab
                Accessible.name: qsTr("Apps, page %1").arg(index + 1)
                Accessible.selected: selected
                Accessible.onPressAction: mark.clicked(null)
                onClicked: dock.pageNavigationRequested(index)

                Rectangle {
                    anchors.centerIn: parent
                    width: SableLook.dp(mark.selected ? 9 : 7)
                    height: width
                    radius: width / 2
                    color: mark.pressed ? SableLook.accent : mark.selected ? SableLook.ink : SableLook.muted
                }
            }
        }
    }

    Row {
        id: buttons

        anchors.bottom: parent.bottom
        height: dock.height - marks.height

        DockButton {
            objectName: "dockHub"
            iconName: "list"
            name: dock.unread ? qsTr("Hub, new notifications") : qsTr("Hub")
            selected: dock.currentPage === -2
            onClicked: dock.pageNavigationRequested(-2)

            SableSplat {
                objectName: "hubSplat"
                x: parent.width / 2 + SableLook.dp(13)
                y: SableLook.dp(6)
                size: SableLook.dp(16)
                visible: dock.unread
            }
        }
        // The sound profile in use; a press shows them all.
        DockButton {
            objectName: "dockProfile"
            iconName: SableLook.soundProfile.glyph
            name: qsTr("Sound profile, %1").arg(SableLook.soundProfile.name)
            onClicked: dock.profilesRequested()
        }
        DockButton {
            objectName: "dockFrames"
            iconName: "house-simple"
            name: qsTr("Home")
            selected: dock.currentPage === -1
            onClicked: dock.pageNavigationRequested(-1)
        }
        DockButton {
            objectName: "dockSearch"
            iconName: "magnifying-glass"
            name: qsTr("Search")
            onClicked: UIStore.openSearch()
        }
        DockButton {
            objectName: "dockCamera"
            iconName: "camera"
            name: qsTr("Camera")
            onClicked: dock.appLaunched({
                "id": "camera",
                "name": qsTr("Camera"),
                "icon": "qrc:/images/camera.svg"
            })
        }
    }
}
