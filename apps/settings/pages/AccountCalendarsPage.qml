pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0

// An account's calendars: which are Personal, which Work, and which are not
// shown. Calendar, the Hub and Cosgrove go by it.
Page {
    id: page

    property var dav: null
    property string accountId: ""
    readonly property var account: dav ? dav.accounts.find(a => a.id === accountId) || null : null
    readonly property var spaces: ["personal", "work", "off"]

    SilicaListView {
        id: view

        objectName: "calendarList"
        anchors.fill: parent
        model: page.account ? page.account.calendars.length : 0

        header: PageHeader {
            title: qsTr("Calendars")
            description: page.account ? page.account.displayName : ""
        }

        delegate: ComboBox {
            id: box

            required property int index
            readonly property var calendar: page.account ? page.account.calendars[index] : null

            objectName: "calendar-" + index
            width: view.width
            label: calendar ? calendar.name : ""
            // The choice itself is what the row shows as its value.
            Binding on currentIndex {
                value: box.calendar ? Math.max(0, page.spaces.indexOf(box.calendar.space)) : 0
            }
            menu: ContextMenu {
                Repeater {
                    model: [qsTr("Personal"), qsTr("Work"), qsTr("Not shown")]

                    MenuItem {
                        required property string modelData
                        required property int index

                        text: modelData
                        onClicked: page.dav.setSpace(page.accountId, box.calendar.id, page.spaces[index])
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }
}
