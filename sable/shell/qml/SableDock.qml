pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick

// The bottom of home, one row: the Hub, home, the numbers of two pages of
// apps, search and the camera. A phone whose keyboard has no keys to call and
// to hang up has a green button after the Hub and a red one before the camera.
// With more pages than two, dots before and after the numbers stand for the
// others. Takes the place of MarathonBottomBar and keeps its interface.
Item {
    id: dock

    property int currentPage: 0
    property int totalPages: 1
    property bool showNotifications: false
    property bool callButtons: typeof DeviceProfile !== "undefined" && DeviceProfile.callButtons === true
    readonly property bool inCall: Modem.callState !== "idle" && Modem.callState !== "terminated"
    readonly property bool unread: NotificationService.notifications.length > 0

    // The first of the two pages with a number: they follow the page on screen.
    property int firstNumber: 0
    readonly property int numbers: Math.min(2, Math.max(1, totalPages))
    readonly property bool more: totalPages > numbers
    readonly property real dotsWidth: more ? SableLook.dp(26) : 0

    function followPage() {
        const shown = Math.max(0, currentPage);
        const last = Math.max(0, totalPages - numbers);
        firstNumber = Math.min(last, Math.max(shown - numbers + 1, Math.min(shown, firstNumber)));
    }

    onCurrentPageChanged: followPage()
    onTotalPagesChanged: followPage()
    Component.onCompleted: followPage()

    signal appLaunched(var app)
    // -2 is the Hub, -1 Frames, 0 and up a page of apps.
    signal pageNavigationRequested(int page)
    // What a keyboard's green and red keys do.
    signal callPressed
    signal endPressed

    height: Constants.bottomBarHeight

    // One of the row, all of its share of the width to press. The one whose
    // page is on screen carries a line over it.
    component DockButton: MouseArea {
        id: button

        property string iconName
        // Written in place of an icon.
        property string number
        property string name
        property bool selected: false
        property color ink: SableLook.ink

        width: (dock.width - 2 * dock.dotsWidth) / (4 + dock.numbers + (dock.callButtons ? 2 : 0))
        height: dock.height
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.selected: selected
        Accessible.onPressAction: button.clicked(null)

        Rectangle {
            x: SableLook.dp(6)
            width: parent.width - 2 * x
            height: SableLook.dp(3)
            visible: button.selected
            color: SableLook.accent
        }
        GlyphIcon {
            anchors.centerIn: parent
            visible: button.iconName !== ""
            name: button.iconName
            size: SableLook.dp(32)
            color: button.pressed ? SableLook.accent : button.ink
        }
        Text {
            anchors.centerIn: parent
            text: button.number
            color: button.pressed ? SableLook.accent : SableLook.ink
            font.family: MTypography.fontFamily
            font.pixelSize: SableLook.dp(16)
            font.weight: Font.Light
        }
    }

    // A dot for each page on that side, three at the most; to the nearest one.
    component Dots: MouseArea {
        id: dots

        property int hidden: 0
        property int nearest: 0

        width: dock.dotsWidth
        height: dock.height
        enabled: hidden > 0
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Apps, page %1").arg(nearest + 1)
        Accessible.ignored: !enabled
        Accessible.onPressAction: dots.clicked(null)
        onClicked: dock.pageNavigationRequested(nearest)

        Row {
            anchors.centerIn: parent
            spacing: SableLook.dp(4)

            Repeater {
                model: Math.min(3, dots.hidden)

                Rectangle {
                    width: SableLook.dp(4)
                    height: width
                    radius: width / 2
                    color: dots.pressed ? SableLook.accent : SableLook.ink
                }
            }
        }
    }

    Rectangle {
        objectName: "dockPlane"
        anchors.fill: parent
        color: SableLook.black
    }

    Row {
        DockButton {
            objectName: "dockHub"
            iconName: "envelope-simple"
            name: dock.unread ? qsTr("Hub, new notifications") : qsTr("Hub")
            selected: dock.currentPage === -2
            onClicked: dock.pageNavigationRequested(-2)

            SableSplat {
                objectName: "hubSplat"
                x: parent.width / 2 + SableLook.dp(11)
                y: SableLook.dp(6)
                size: SableLook.dp(16)
                visible: dock.unread
            }
        }
        DockButton {
            objectName: "dockCall"
            visible: dock.callButtons
            iconName: "phone"
            name: qsTr("Phone")
            ink: SableLook.call
            onClicked: dock.callPressed()
        }
        DockButton {
            objectName: "dockFrames"
            iconName: "house-simple"
            name: qsTr("Home")
            selected: dock.currentPage === -1
            onClicked: dock.pageNavigationRequested(-1)
        }
        Dots {
            objectName: "dockEarlier"
            hidden: dock.firstNumber
            nearest: dock.firstNumber - 1
        }
        Repeater {
            model: dock.numbers

            DockButton {
                required property int index
                readonly property int page: dock.firstNumber + index

                objectName: "dockApps" + page
                number: page + 1
                name: qsTr("Apps, page %1").arg(page + 1)
                selected: dock.currentPage === page
                onClicked: dock.pageNavigationRequested(page)
            }
        }
        Dots {
            objectName: "dockLater"
            hidden: dock.totalPages - dock.firstNumber - dock.numbers
            nearest: dock.firstNumber + dock.numbers
        }
        DockButton {
            objectName: "dockSearch"
            iconName: "magnifying-glass"
            name: qsTr("Search")
            onClicked: UIStore.openSearch()
        }
        DockButton {
            objectName: "dockEnd"
            visible: dock.callButtons
            iconName: "phone-disconnect"
            name: dock.inCall ? qsTr("End call") : qsTr("Running apps")
            ink: SableLook.alert
            onClicked: dock.endPressed()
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
