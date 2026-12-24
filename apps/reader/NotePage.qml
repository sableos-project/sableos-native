import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// What the owner writes about words in a book. Enter keeps it, Shift and
// Enter begin a new line, Back leaves it as it was.
SablePage {
    id: page

    property string quote
    property alias text: words.text
    property var done: text => {}

    function save() {
        const text = words.text.trim();
        pageStack.pop();
        done(text);
    }

    objectName: "notePage"
    onStatusChanged: if (status === PageStatus.Active) {
        words.cursorPosition = words.length;
        words.forceActiveFocus();
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Note")
        icon: "check"
        iconName: qsTr("Keep it")
        onIconClicked: page.save()
    }
    Rectangle {
        x: 16 * page.u
        anchors.verticalCenter: said.verticalCenter
        width: 3 * page.u
        height: said.height
        color: Look.accent
    }
    Text {
        id: said

        objectName: "quote"
        anchors.top: title.bottom
        anchors.topMargin: 12 * page.u
        x: 28 * page.u
        width: parent.width - x - 16 * page.u
        text: page.quote
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        maximumLineCount: 3
        elide: Text.ElideRight
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 15 * page.u
    }
    Flickable {
        id: paper

        anchors {
            top: said.bottom
            topMargin: 14 * page.u
            bottom: hint.top
        }
        x: 16 * page.u
        width: parent.width - 2 * x
        contentHeight: words.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        TextEdit {
            id: words

            objectName: "noteText"
            width: paper.width
            height: Math.max(implicitHeight, paper.height)
            wrapMode: TextEdit.Wrap
            textFormat: TextEdit.PlainText
            color: Look.ink
            selectionColor: Look.accent
            font.family: Theme.fontFamily
            font.pixelSize: 18 * page.u
            onCursorRectangleChanged: {
                const at = cursorRectangle;
                if (at.y < paper.contentY)
                    paper.contentY = at.y;
                else if (at.y + at.height > paper.contentY + paper.height)
                    paper.contentY = at.y + at.height - paper.height;
            }
            Keys.onPressed: event => {
                const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                if (enter && !(event.modifiers & Qt.ShiftModifier)) {
                    page.save();
                    event.accepted = true;
                }
            }
        }
    }
    Text {
        id: hint

        anchors.bottom: parent.bottom
        width: parent.width
        height: 24 * page.u
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: qsTr("Enter keep it \u00B7 Shift Enter new line \u00B7 Back leave it")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }
}
