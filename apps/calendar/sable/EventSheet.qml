import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// One event. E edits it, D deletes it.
SablePage {
    id: page

    property var app
    property var eventId
    // The last of it, while a delete closes this page.
    property var event: ({})
    readonly property var current: app.eventById(eventId)

    objectName: "eventSheet"
    onCurrentChanged: if (current)
        event = current

    function remove() {
        if (!event.readOnly && app.deleteEvent(eventId))
            pageStack.pop();
    }

    keyed: key => {
        if (key.isAutoRepeat)
            return false;
        switch (key.key) {
        case Qt.Key_E:
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            app.editEvent(event);
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            remove();
            return true;
        }
        return false;
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("Event")
        icon: page.event.readOnly ? "" : "delete"
        iconName: qsTr("Delete")
        icon2: page.event.readOnly ? "" : "edit"
        icon2Name: qsTr("Edit")
        onIconClicked: page.remove()
        onIcon2Clicked: page.app.editEvent(page.event)
    }
    SilicaFlickable {
        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: column.height + 32 * page.u
        clip: true

        Column {
            id: column

            x: 16 * page.u
            y: 14 * page.u
            width: parent.width - 2 * x
            spacing: 14 * page.u

            Text {
                objectName: "eventTitle"
                width: parent.width
                text: page.event.title || ""
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 24 * page.u
                font.weight: Font.Light
            }
            Line {
                icon: "clock"
                text: page.event.date ? page.app.dateText(page.event) : ""
                detail: page.event.date ? page.app.timeRangeText(page.event) : ""
            }
            Line {
                icon: "place"
                text: page.event.location || ""
            }
            Line {
                icon: "repeat"
                text: page.event.recurring && page.event.recurring !== "none" ? page.app.repeatText(page.event.recurring) : ""
            }
            Line {
                icon: "bell"
                text: page.event.reminder >= 0 ? page.app.reminderText(page.event.reminder) : ""
            }
            Line {
                icon: "note"
                text: page.event.description || ""
            }
            Line {
                icon: "lock"
                text: page.event.readOnly ? qsTr("From a calendar on the web, which can't be changed here") : ""
            }
        }
    }

    component Line: Item {
        id: line

        property string icon
        property string text
        property string detail

        width: parent.width
        height: Math.max(24 * page.u, texts.height)
        visible: text !== ""

        SableIcon {
            name: line.icon
            size: 22 * page.u
            color: Look.accent
        }
        Column {
            id: texts

            x: 36 * page.u
            width: parent.width - x

            Text {
                width: parent.width
                text: line.text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * page.u
            }
            Text {
                width: parent.width
                visible: text !== ""
                text: line.detail
                wrapMode: Text.Wrap
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * page.u
            }
        }
    }
}
