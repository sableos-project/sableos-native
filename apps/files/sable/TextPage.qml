import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// A text file, to read: Space goes a page on, T and B to its ends, O opens
// it in another app.
SablePage {
    id: page

    property string name
    property string url
    property string text
    property bool truncated

    objectName: "textPage"

    function go(y) {
        sheet.contentY = Math.max(0, Math.min(y, sheet.contentHeight - sheet.height));
    }

    keyed: event => {
        const screen = sheet.height * 0.9;
        switch (event.key) {
        case Qt.Key_Down:
            go(sheet.contentY + 48 * u);
            return true;
        case Qt.Key_Up:
            go(sheet.contentY - 48 * u);
            return true;
        case Qt.Key_Space:
            go(sheet.contentY + (event.modifiers & Qt.ShiftModifier ? -screen : screen));
            return true;
        case Qt.Key_T:
            go(0);
            return true;
        case Qt.Key_B:
            go(sheet.contentHeight);
            return true;
        case Qt.Key_O:
            Qt.openUrlExternally(url);
            return true;
        }
        return false;
    }
    onStatusChanged: if (status === PageStatus.Active)
        forceActiveFocus()

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.name
        icon: "forward"
        iconName: qsTr("Open in another app")
        onIconClicked: Qt.openUrlExternally(page.url)
    }
    SilicaFlickable {
        id: sheet

        anchors {
            top: heading.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        contentHeight: content.height + 24 * page.u

        Text {
            id: content

            objectName: "textContent"
            x: 16 * page.u
            y: 12 * page.u
            width: parent.width - 2 * x
            text: page.text + (page.truncated ? "\n\n" + qsTr("This is the start of the file.") : "") // i18n: literal
            textFormat: Text.PlainText
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 16 * page.u
        }

        VerticalScrollDecorator {}
    }
}
