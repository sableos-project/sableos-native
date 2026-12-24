import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// A book of the library: what it says of itself, and its file.
SablePage {
    id: page

    property var app
    property var book: ({})
    property var told: null

    function scroll(by) {
        paper.contentY = Math.max(0, Math.min(Math.max(0, paper.contentHeight - paper.height), paper.contentY + by * 60 * u));
    }

    objectName: "aboutPage"
    Component.onCompleted: app.service.ask("About", "s", [book.path], json => page.told = JSON.parse(json))
    onStatusChanged: if (status === PageStatus.Active)
        page.forceActiveFocus()
    keyed: event => {
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Space:
            scroll(1);
            return true;
        case Qt.Key_Up:
            scroll(-1);
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            app.openBook(book.path, null, true);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.book.title || ""
        icon: "open-book"
        iconName: qsTr("Read")
        onIconClicked: page.app.openBook(page.book.path, null, true)
    }
    Flickable {
        id: paper

        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: facts.height + 32 * page.u
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        BookCover {
            x: 16 * page.u
            y: 16 * page.u
            width: 96 * page.u
            height: 140 * page.u
            u: page.u
            book: page.book
        }
        Column {
            id: facts

            x: 128 * page.u
            y: 14 * page.u
            width: parent.width - x - 16 * page.u
            spacing: 10 * page.u

            Repeater {
                model: {
                    const told = page.told || {};
                    const book = page.book;
                    return [[qsTr("Author"), book.author], [qsTr("Read so far"), book.fault ? "" : Reading.percent(book.progress || 0)], [qsTr("Series"), told.series], [qsTr("Pages"), told.pages ? String(told.pages) : ""], [qsTr("Language"), told.language], [qsTr("Publisher"), told.publisher], [qsTr("Published"), told.published], [qsTr("Subjects"), told.subjects], [qsTr("About it"), told.text], [qsTr("File"), told.file ? told.file + ", " + Reading.bytes(told.size) : ""], [qsTr("Folder"), told.folder]].filter(f => f[1]);
                }

                Column {
                    required property var modelData

                    objectName: "fact"
                    width: facts.width

                    Text {
                        width: parent.width
                        text: parent.modelData[0]
                        color: Look.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 13 * page.u
                    }
                    Text {
                        width: parent.width
                        text: parent.modelData[1]
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                        color: Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 16 * page.u
                    }
                }
            }
        }
    }
}
