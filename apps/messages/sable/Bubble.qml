pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0 as M
import Marathon.Platform 1.0
import "ui"
import "ui/Look.js" as Look

// One message: theirs at the left, yours at the right with a line in the
// accent colour. The focused one has an outline.
M.ListItem {
    id: root

    property real u: 1
    property var message
    property string day // over the first message of a day
    readonly property bool mine: message.isOutgoing
    readonly property bool failed: message.status === "failed"
    readonly property bool lit: activeFocus || highlighted
    readonly property var pictures: (message.attachments || []).map(a => ({
                id: a.id,
                name: a.name,
                picture: a.contentType.indexOf("image/") === 0,
                path: Sms.openAttachment(a.id, a.name)
            }))

    signal menuRequested
    signal pictureOpened(string path)

    contentHeight: box.y + box.height + (foot.visible ? foot.height : 0) + 5 * u
    highlightedColor: "transparent"
    openMenuOnPressAndHold: false
    onPressAndHold: menuRequested()
    Accessible.name: (mine ? qsTr("You") + ": " : "") + (message.text || qsTr("Picture"))

    Text {
        id: heading

        objectName: "day"
        width: parent.width
        height: visible ? 30 * root.u : 0
        visible: root.day !== ""
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: root.day
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 13 * root.u
    }
    Rectangle {
        id: box

        readonly property real most: root.width * 0.82

        x: root.mine ? root.width - width - 12 * root.u : 12 * root.u
        y: heading.height + 2 * root.u
        width: inner.width + 24 * root.u
        height: inner.height + 14 * root.u
        radius: 3 * root.u
        color: Look.raised
        border.width: root.lit ? Math.max(1, 1.5 * root.u) : 0
        border.color: Look.accent

        Rectangle {
            anchors.right: parent.right
            width: 3 * root.u
            height: parent.height
            color: root.failed ? Look.alert : root.message.status === "later" ? Look.muted : Look.accent
            visible: root.mine
        }
        Column {
            id: inner

            x: 12 * root.u
            y: 7 * root.u
            spacing: 6 * root.u

            Repeater {
                model: root.pictures

                Item {
                    id: attached

                    required property var modelData

                    width: modelData.picture ? 200 * root.u : fileName.implicitWidth
                    height: modelData.picture ? 150 * root.u : fileName.implicitHeight

                    Image {
                        objectName: "bubblePicture"
                        anchors.fill: parent
                        visible: attached.modelData.picture
                        fillMode: Image.PreserveAspectCrop
                        sourceSize.width: width
                        asynchronous: true
                        source: visible && attached.modelData.path !== "" ? "file://" + attached.modelData.path : ""

                        MouseArea {
                            anchors.fill: parent
                            onClicked: root.pictureOpened(attached.modelData.path)
                        }
                    }
                    Text {
                        id: fileName

                        visible: !attached.modelData.picture
                        text: attached.modelData.name
                        textFormat: Text.PlainText
                        color: Look.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 15 * root.u
                    }
                }
            }
            Text {
                objectName: "messageText"
                width: Math.min(implicitWidth, box.most - 24 * root.u)
                visible: text !== ""
                text: root.message.status === "waiting" ? qsTr("Picture message") : root.message.text
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * root.u
            }
        }
    }
    Text {
        id: foot

        objectName: "foot"
        anchors.top: box.bottom
        x: root.mine ? root.width - width - 14 * root.u : 14 * root.u
        height: 18 * root.u
        verticalAlignment: Text.AlignVCenter
        visible: text !== ""
        // The second SIM is named, wherever it carried a message.
        readonly property string sim: root.message.sim === 2 ? qsTr("SIM 2") : ""
        readonly property string words: root.failed ? qsTr("Not sent. Enter to try again") : root.message.status === "later" ? qsTr("Goes at %1").arg(new Date(root.message.timestamp).toLocaleTimeString(Qt.locale(), Locale.ShortFormat)) : root.message.status === "sending" ? qsTr("Sending…") : root.message.status === "incomplete" ? qsTr("Part of this message didn't arrive") : root.message.status === "waiting" ? qsTr("Waiting for the mobile network") : root.message.showTime ? new Date(root.message.timestamp).toLocaleTimeString(Qt.locale(), Locale.ShortFormat) : ""
        text: words !== "" && sim !== "" ? words + " · " + sim : words
        color: root.failed ? Look.alert : Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * root.u
    }
}
