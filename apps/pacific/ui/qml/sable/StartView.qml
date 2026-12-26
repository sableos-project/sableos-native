pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Shipwright.Pacific 1.0
import "../components"
import "../js/logic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// A new tab: the sites opened most and the newest bookmarks. A letter starts
// an address; Down goes into the list.
FocusScope {
    id: view

    property var browser
    readonly property real u: units.u
    readonly property bool privateTab: browser ? browser.privateMode : false

    signal searchClicked
    signal openUrl(string url)
    signal pushPage(string page)

    // The rows shown, in order.
    function rows() {
        return [...column.children].filter(c => c instanceof SiteRow && c.visible);
    }

    function move(by) {
        const all = rows();
        const next = all[Math.max(0, all.findIndex(r => r.activeFocus) + by)];
        if (!next)
            return;
        next.forceActiveFocus();
        const at = next.mapToItem(column, 0, 0).y;
        flick.contentY = Math.max(0, Math.min(at, Math.max(flick.contentY, at + next.height - flick.height)));
        if (next === all[0])
            flick.contentY = 0;
    }

    ScreenUnits {
        id: units

        across: view.width
        down: view.height
    }
    component SiteRow: ListRow {
        id: site

        required title
        required property string url
        required property string icon

        width: view.width
        contentHeight: 50 * view.u
        u: view.u
        lead: 56
        detail: Logic.host(url)
        onClicked: view.openUrl(url)

        LetterIcon {
            x: 16 * view.u
            y: (site.contentHeight - height) / 2
            width: 28 * view.u
            text: Logic.initial(site.title, site.url)
            url: site.url
            iconSource: site.icon
        }
    }

    onVisibleChanged: if (visible)
        forceActiveFocus()
    Keys.onDownPressed: move(1)
    Keys.onUpPressed: move(-1)

    Rectangle {
        anchors.fill: parent
        color: Look.black
    }
    TitleBar {
        id: heading

        width: parent.width
        u: view.u
        title: view.privateTab ? qsTr("Private tab") : qsTr("New tab")
        icon: "history"
        iconName: qsTr("History")
        icon2: "favourite"
        icon2Name: qsTr("Bookmarks")
        onIconClicked: view.pushPage("HistoryPage.qml")
        onIcon2Clicked: view.pushPage("BookmarksPage.qml")
    }
    Flickable {
        id: flick

        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: column.height
        clip: true

        Column {
            id: column

            width: parent.width

            Text {
                x: 16 * view.u
                width: parent.width - 2 * x
                visible: view.privateTab
                bottomPadding: 14 * view.u
                wrapMode: Text.Wrap
                text: qsTr("Pages you open here aren't saved to history, and their cookies go when you close the last private tab. Downloads and bookmarks stay. Sites and your network can still see what you visit.")
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * view.u
            }
            ListHeading {
                width: parent.width
                u: view.u
                visible: top.count > 0 && !view.privateTab
                text: qsTr("Often visited")
            }
            Repeater {
                model: PacificList {
                    id: top

                    kind: "topSites"
                    limit: 6
                    revision: Pacific.revision
                }

                SiteRow {
                    visible: !view.privateTab
                }
            }
            ListHeading {
                width: parent.width
                u: view.u
                visible: saved.count > 0
                text: qsTr("Bookmarks")
            }
            Repeater {
                model: PacificList {
                    id: saved

                    kind: "recentBookmarks"
                    limit: 6
                    revision: Pacific.revision
                }

                SiteRow {}
            }
        }
        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: view.u
        visible: top.count === 0 && saved.count === 0 && !view.privateTab
        title: qsTr("Type an address or a search")
        text: qsTr("The sites you open most will be here.")
    }
}
