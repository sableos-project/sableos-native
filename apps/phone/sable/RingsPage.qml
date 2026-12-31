import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "People.js" as People
import "ui"

// Who rings with what: the groups of callers, then each person with a
// ringtone or vibration of their own.
SablePage {
    id: page

    property var desk
    readonly property var rings: desk.rings
    readonly property var people: desk.contacts.map(c => ({
                contact: c,
                what: rings.summary("person", People.numbers(c).map(n => n.value))
            })).filter(p => p.what !== "")

    objectName: "ringsPage"

    function groupRow(group, icon, title, usual) {
        return {
            id: group,
            section: qsTr("Callers"),
            icon: icon,
            title: title,
            detail: rings.summary(group, []) || usual,
            act: () => desk.page("RingPage.qml", {
                    group: group
                })
        };
    }

    onStatusChanged: if (status === PageStatus.Active) {
        rings.refresh();
        list.focusRow(list.currentIndex);
    }
    Component.onCompleted: rings.refresh()

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Ringtones")
    }
    RowList {
        id: list

        objectName: "rows"
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        u: page.u
        currentIndex: 0
        rows: [page.groupRow("favourites", "favourite", qsTr("Favourites"), qsTr("As other calls")), page.groupRow("unknown", "person", qsTr("Not in contacts"), qsTr("As other calls")), page.groupRow("all", "calls", qsTr("Everyone"), qsTr("The phone's ringtone"))].concat(page.people.length > 0 ? page.people.map(p => ({
                    id: "person" + p.contact.id,
                    section: qsTr("People"),
                    icon: "person",
                    title: p.contact.name,
                    detail: p.what,
                    act: () => page.desk.ringOf(p.contact)
                })) : [
            {
                id: "none",
                section: qsTr("People"),
                icon: "info",
                note: true,
                title: qsTr("Nobody has their own yet"),
                detail: qsTr("Open a person and choose Ringtone.")
            }
        ])
    }
}
