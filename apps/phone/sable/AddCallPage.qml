import QtQuick
import Sailfish.Silica 1.0
import "ui"

// A second call: the keypad, and the people the number may be. The call that
// is up goes on hold when the new one is made.
SablePage {
    id: page

    property var desk

    objectName: "addCallPage"
    keyed: event => pad.key(event)
    onStatusChanged: if (status === PageStatus.Active)
        desk.host.dialedNumber = ""

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("Add call")
    }
    DialPad {
        id: pad

        objectName: "dialPad"
        anchors {
            top: heading.bottom
            bottom: bar.top
        }
        width: parent.width
        u: page.u
        desk: page.desk
    }
    ActionBar {
        id: bar

        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "back",
                icon: "previous",
                name: qsTr("Back to the call")
            }
        ]
        onPicked: pageStack.pop()
    }
}
