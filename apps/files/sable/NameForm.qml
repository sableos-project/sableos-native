import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// A name for a new folder, or a new one for a file.
SablePage {
    id: page

    property string title
    property alias name: field.text
    readonly property bool wrong: name.indexOf("/") >= 0

    signal named(string name)

    objectName: "nameForm"
    // Ready to type: the name without its ending selected.
    onStatusChanged: if (status === PageStatus.Active) {
        field.input.forceActiveFocus();
        const dot = name.lastIndexOf(".");
        field.input.select(0, dot > 0 ? dot : name.length);
    }

    function done() {
        const name = field.text.trim();
        if (name === "" || wrong)
            return;
        pageStack.pop();
        page.named(name);
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.title
        icon: "check"
        iconName: qsTr("Save")
        onIconClicked: page.done()
    }
    Field {
        id: field

        objectName: "nameField"
        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        label: qsTr("Name")
        onEntered: page.done()
    }
    Text {
        anchors {
            top: field.bottom
            topMargin: 8 * page.u
        }
        x: 16 * page.u
        visible: page.wrong
        text: qsTr("A name can't contain /")
        color: Look.alert
        font.family: Theme.fontFamily
        font.pixelSize: 15 * page.u
    }
}
