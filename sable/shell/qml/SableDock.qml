pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick

// Home's bottom row: the Hub, Frames and the apps, and the camera. Takes the
// place of MarathonBottomBar and keeps its interface.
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

    component DockButton: MouseArea {
        id: button

        property string iconName
        property string name
        property bool selected: false
        // The page shown now is lit; the other pages are muted.
        property bool page: true

        width: SableLook.dp(64)
        height: dock.height
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.onPressAction: button.clicked(null)

        GlyphIcon {
            anchors.centerIn: parent
            name: button.iconName
            size: SableLook.dp(29)
            color: button.pressed ? SableLook.accent : button.selected || !button.page ? SableLook.ink : SableLook.muted
        }

        Rectangle {
            objectName: "underline"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            width: SableLook.dp(30)
            height: SableLook.dp(2)
            color: SableLook.accent
            visible: button.selected
        }
    }

    Rectangle {
        objectName: "dockPlane"
        anchors.fill: parent
        color: SableLook.black
    }

    Rectangle {
        anchors.top: parent.top
        width: parent.width
        height: SableLook.hairline
        color: SableLook.line
    }

    DockButton {
        id: hub

        objectName: "dockHub"
        x: SableLook.dp(4)
        iconName: "tray"
        name: dock.unread ? qsTr("Hub, new notifications") : qsTr("Hub")
        selected: dock.currentPage === -2
        onClicked: dock.pageNavigationRequested(-2)

        SableSplat {
            objectName: "hubSplat"
            x: parent.width / 2 + SableLook.dp(10)
            y: parent.height / 2 - SableLook.dp(20)
            visible: dock.unread
        }
    }

    DockButton {
        objectName: "dockFrames"
        x: Math.round(dock.width / 2) - width
        iconName: "squares-four"
        name: qsTr("Frames")
        selected: dock.currentPage === -1
        onClicked: dock.pageNavigationRequested(-1)
    }

    DockButton {
        objectName: "dockApps"
        x: Math.round(dock.width / 2)
        iconName: "dots-nine"
        name: qsTr("Apps")
        selected: dock.currentPage >= 0
        // From a later page of apps, back to the first.
        onClicked: dock.pageNavigationRequested(0)

        // Which page of apps, when there is more than one.
        Row {
            objectName: "appPages"
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: SableLook.dp(5)
            spacing: SableLook.dp(4)
            visible: dock.currentPage >= 0 && dock.totalPages > 1

            Repeater {
                model: dock.totalPages

                Rectangle {
                    required property int index

                    width: SableLook.dp(3)
                    height: width
                    radius: width / 2
                    color: index === dock.currentPage ? SableLook.ink : SableLook.muted
                    opacity: index === dock.currentPage ? 1 : 0.5
                }
            }
        }
    }

    // The sound profile in use; a press shows them all.
    DockButton {
        objectName: "dockProfile"
        // Between the pages' buttons and the camera.
        x: Math.round((dock.width / 2 + SableLook.dp(64) + dock.width - SableLook.dp(68)) / 2 - width / 2)
        page: false
        iconName: SableLook.soundProfile.glyph
        name: qsTr("Sound profile, %1").arg(SableLook.soundProfile.name)
        onClicked: dock.profilesRequested()
    }

    DockButton {
        objectName: "dockCamera"
        x: dock.width - width - SableLook.dp(4)
        page: false
        iconName: "camera"
        name: qsTr("Camera")
        onClicked: dock.appLaunched({
            "id": "camera",
            "name": qsTr("Camera"),
            "icon": "qrc:/images/camera.svg"
        })
    }
}
