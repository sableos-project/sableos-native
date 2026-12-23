import QtQuick
import Sailfish.Silica 1.0
import "../Phone.js" as Phone
import "People.js" as People
import "ui"
import "ui/Look.js" as Look

// A person: initials, name and first number.
ListRow {
    id: row

    property var contact
    // As listed: "Chen, Maya" by last name.
    property string name: contact ? contact.name : ""

    contentHeight: 50 * u
    title: contact ? name || Phone.format(contact.phone) : ""
    detail: {
        const list = contact ? People.numbers(contact) : [];
        return list.length > 1 ? qsTr("%1 numbers").arg(list.length) : list.length === 1 && contact.name ? Phone.format(list[0].value) : "";
    }
    lead: 70

    Rectangle {
        x: 16 * row.u
        y: (row.contentHeight - height) / 2
        width: 40 * row.u
        height: width
        radius: 4 * row.u
        color: Look.line

        Text {
            anchors.centerIn: parent
            text: Phone.initials(row.contact ? row.contact.name : "") || "#"
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 16 * row.u
        }
    }
    SableIcon {
        anchors.right: parent.right
        anchors.rightMargin: row.tail * row.u
        y: (row.contentHeight - height) / 2
        visible: !!(row.contact && row.contact.favorite)
        name: "favourite"
        size: 17 * row.u
        color: Look.accent
    }
}
