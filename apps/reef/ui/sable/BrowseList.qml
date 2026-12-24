import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Shipwright.Reef 1.0
import "ui"

// Every app, or those of one category or collection.
SablePage {
    id: page

    property string kind: "all"
    property string browseId
    property string title

    objectName: "browsePage"
    keyed: event => list.keyed(event)

    // The list is shared by these pages: this one's again when back on it.
    onStatusChanged: if (status === PageStatus.Activating)
        Reef.browse(kind, browseId)
    else if (status === PageStatus.Active)
        list.toRow(list.currentIndex)
    Component.onCompleted: Reef.browse(kind, browseId)

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.title
        note: list.count > 0 ? list.count : ""
    }
    AppList {
        id: list

        objectName: "browseList"
        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        u: page.u
        model: Reef.browseModel
        onOpened: name => pageStack.push(Qt.resolvedUrl("AppPage.qml"), {
                packageName: name
            })
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: qsTr("No apps here yet")
    }
}
