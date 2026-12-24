import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"

// The name of a new folder.
SablePage {
    id: page

    signal named(string name)

    objectName: "folderForm"
    onStatusChanged: if (status === PageStatus.Active)
        field.forceActiveFocus()

    function done() {
        const name = field.text.trim().replace(/^#/, "");
        if (name === "")
            return;
        page.named(name);
        pageStack.pop();
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("New folder")
        icon: "check"
        iconName: qsTr("Save")
        onIconClicked: page.done()
    }
    Field {
        id: field

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        label: qsTr("Name")
        onEntered: page.done()
    }
}
