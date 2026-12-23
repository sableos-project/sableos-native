pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../Phone.js" as Phone
import "ui"
import "ui/Look.js" as Look

// The letters that call someone when held. Opened with a number it waits for
// the letter to put it on; a touch picks one too.
SablePage {
    id: page

    property var desk
    property string number
    property string name
    readonly property bool choosing: number !== ""
    readonly property var letters: "abcdefghijklmnopqrstuvwxyz".split("").filter(l => choosing || desk.speedKeys[l])

    objectName: "speedDialPage"

    function put(letter) {
        desk.setSpeedKey(letter, number, name);
        Notices.show(qsTr("Hold %1 on a list to call %2").arg(letter.toUpperCase()).arg(name || Phone.format(number)));
        pageStack.pop();
    }

    function pick(letter) {
        if (choosing)
            return put(letter);
        const entry = desk.speedKeys[letter];
        menu.show(entry.name || Phone.format(entry.number), [desk.callLine(entry.number),
            {
                icon: "delete",
                name: qsTr("Take off %1").arg(letter.toUpperCase()),
                act: () => desk.setSpeedKey(letter, "")
            }
        ]);
    }

    keyed: event => {
        if (choosing && /^[a-z]$/i.test(event.text) && !event.isAutoRepeat) {
            put(event.text.toLowerCase());
            return true;
        }
        if (event.key === Qt.Key_Down && !list.activeFocus && list.count > 0) {
            list.currentIndex = 0;
            list.currentItem.forceActiveFocus();
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.choosing ? qsTr("Press a letter") : qsTr("Speed dial")
        note: page.choosing ? page.name || Phone.format(page.number) : ""
    }
    SilicaListView {
        id: list

        objectName: "speedKeys"
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.letters
        currentIndex: -1
        delegate: ListRow {
            id: row

            required property string modelData
            readonly property var entry: page.desk.speedKeys[modelData] || null

            width: list.width
            contentHeight: 48 * u
            u: page.u
            lead: 56
            title: entry ? entry.name || Phone.format(entry.number) : qsTr("Free")
            detail: entry && entry.name ? Phone.format(entry.number) : ""
            onClicked: page.pick(modelData)

            Text {
                x: 16 * row.u
                width: 28 * row.u
                y: (row.contentHeight - height) / 2
                horizontalAlignment: Text.AlignHCenter
                text: row.modelData.toUpperCase()
                color: Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 21 * row.u
            }
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: qsTr("No speed dial yet")
        text: qsTr("Choose Speed dial in the menu of a person or a call, then press a letter.")
    }
}
