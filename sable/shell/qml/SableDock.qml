pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick

// The bottom of home, as BlackBerry 10's: a mark for each page over the sound
// profile, search and the camera. Takes the place of MarathonBottomBar and keeps its
// interface.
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

    // One of the row under the marks.
    component DockButton: MouseArea {
        id: button

        property string iconName
        property string name

        anchors.bottom: parent.bottom
        width: SableLook.dp(64)
        height: dock.height - marks.height
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.onPressAction: button.clicked(null)

        GlyphIcon {
            anchors.centerIn: parent
            name: button.iconName
            size: SableLook.dp(27)
            color: button.pressed ? SableLook.accent : SableLook.ink
        }
    }

    // One page: the page on screen is lit, the others are muted.
    component Mark: MouseArea {
        id: mark

        property int page
        property string name
        property string iconName
        readonly property bool selected: dock.currentPage === page
        readonly property color tint: pressed ? SableLook.accent : selected ? SableLook.ink : SableLook.muted

        width: SableLook.dp(24)
        height: marks.height
        Accessible.role: Accessible.PageTab
        Accessible.name: name
        Accessible.selected: selected
        Accessible.onPressAction: mark.clicked(null)
        onClicked: dock.pageNavigationRequested(page)

        GlyphIcon {
            anchors.centerIn: parent
            visible: mark.iconName !== ""
            name: mark.iconName
            size: SableLook.dp(14)
            weight: "bold"
            color: mark.tint
        }
        Rectangle {
            anchors.centerIn: parent
            visible: mark.iconName === ""
            width: SableLook.dp(mark.selected ? 7 : 5)
            height: width
            radius: width / 2
            color: mark.tint
        }
    }

    Rectangle {
        objectName: "dockPlane"
        anchors.fill: parent
        color: SableLook.black
    }

    // The Hub, home and a dot for each page of apps.
    Row {
        id: marks

        objectName: "dockMarks"
        anchors.horizontalCenter: parent.horizontalCenter
        height: SableLook.dp(18)

        Mark {
            objectName: "dockHub"
            page: -2
            iconName: "list"
            name: dock.unread ? qsTr("Hub, new notifications") : qsTr("Hub")

            SableSplat {
                objectName: "hubSplat"
                x: parent.width / 2 + SableLook.dp(3)
                y: -SableLook.dp(1)
                size: SableLook.dp(9)
                visible: dock.unread
            }
        }
        Mark {
            objectName: "dockFrames"
            page: -1
            iconName: "house-simple"
            name: qsTr("Home")
        }
        Repeater {
            model: Math.max(1, dock.totalPages)

            Mark {
                required property int index

                objectName: "dockApps" + index
                page: index
                name: qsTr("Apps, page %1").arg(index + 1)
            }
        }
    }

    // The sound profile in use; a press shows them all.
    DockButton {
        objectName: "dockProfile"
        x: SableLook.dp(4)
        iconName: SableLook.soundProfile.glyph
        name: qsTr("Sound profile, %1").arg(SableLook.soundProfile.name)
        onClicked: dock.profilesRequested()
    }

    DockButton {
        objectName: "dockSearch"
        anchors.horizontalCenter: parent.horizontalCenter
        iconName: "magnifying-glass"
        name: qsTr("Search")
        onClicked: UIStore.openSearch()
    }

    DockButton {
        objectName: "dockCamera"
        x: dock.width - width - SableLook.dp(4)
        iconName: "camera"
        name: qsTr("Camera")
        onClicked: dock.appLaunched({
            "id": "camera",
            "name": qsTr("Camera"),
            "icon": "qrc:/images/camera.svg"
        })
    }
}
