pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// A book in a catalog: what it is, and Enter to get it, then to read it.
SablePage {
    id: page

    property var app
    property var book: ({
            title: "",
            files: []
        })
    property string file // where it goes on the phone
    property int got: -1 // percent, or -1 before it is asked for
    property string problem
    readonly property bool ready: got >= 100

    objectName: "offerPage"
    // One that the shelf has is read, not taken a second time.
    Component.onCompleted: {
        const mine = Reading.owned(app.books, book);
        if (mine) {
            file = mine.path;
            got = 100;
        }
    }

    function take(offer) {
        problem = "";
        got = 0;
        app.service.ask("GetBook", "sss", [offer.url, book.title, offer.kind], path => {
            page.file = path;
            check();
        }, fail);
    }

    function fail(name, words) {
        got = -1;
        problem = String(words || name);
    }

    function check() {
        app.service.ask("Got", "s", [file], percent => {
            page.got = percent;
            if (page.ready)
                app.refresh();
        }, fail);
    }

    function go() {
        if (ready)
            pageStack.replace(Qt.resolvedUrl("BookPage.qml"), {
                app: app,
                path: file
            });
        else if (got < 0)
            take(book.files[0]);
    }

    function scroll(by) {
        about.contentY = Math.max(0, Math.min(Math.max(0, about.contentHeight - about.height), about.contentY + by * 80 * u));
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_G:
        case Qt.Key_R:
            if (!event.isAutoRepeat)
                go();
            return true;
        case Qt.Key_Down:
        case Qt.Key_Space:
            scroll(1);
            return true;
        case Qt.Key_Up:
            scroll(-1);
            return true;
        }
        const n = Number(event.text);
        if (n >= 1 && n <= book.files.length && got < 0) {
            take(book.files[n - 1]);
            return true;
        }
        return false;
    }

    Timer {
        interval: 700
        repeat: true
        running: page.file !== "" && page.got >= 0 && !page.ready
        onTriggered: page.check()
    }
    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.book.title
    }
    BookCover {
        id: cover

        x: 16 * page.u
        anchors.top: title.bottom
        anchors.topMargin: 14 * page.u
        width: 96 * page.u
        height: 144 * page.u
        u: page.u
        book: page.book
    }
    Flickable {
        id: about

        objectName: "about"
        anchors {
            left: cover.right
            leftMargin: 16 * page.u
            right: parent.right
            rightMargin: 16 * page.u
            top: cover.top
            bottom: state.top
            bottomMargin: 6 * page.u
        }
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentHeight: words.height

        Column {
            id: words

            width: about.width
            spacing: 6 * page.u

            Words {
                text: page.book.title
                size: 20
                color: Look.ink
                font.weight: Font.DemiBold
            }
            Words {
                text: page.book.author || ""
                size: 16
                color: Look.accent
            }
            Words {
                text: page.book.about || qsTr("The catalog says no more about it.")
            }
        }
    }
    Text {
        id: state

        objectName: "state"
        anchors.bottom: bar.top
        width: parent.width
        height: 28 * page.u
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: page.problem !== "" ? qsTr("It did not come: %1").arg(page.problem) : page.ready ? qsTr("In your books. Enter reads it.") : page.got >= 0 ? qsTr("Getting it: %1%").arg(page.got) : qsTr("Enter gets it")
        color: page.problem !== "" ? Look.alert : Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 13 * page.u

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width * Math.max(0, page.got) / 100
            height: 2 * page.u
            color: Look.accent
            visible: page.got >= 0 && !page.ready
        }
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: page.ready ? [
            {
                id: "read",
                icon: "open-book",
                name: qsTr("Read"),
                on: true
            }
        ] : page.book.files.map((offer, i) => ({
                    id: String(i),
                    icon: "download",
                    name: offer.kind.toUpperCase(),
                    on: i === 0,
                    off: page.got >= 0
                }))
        onPicked: id => {
            if (id === "read")
                page.go();
            else if (page.got < 0)
                page.take(page.book.files[Number(id)]);
        }
    }

    component Words: Text {
        property real size: 14

        width: parent ? parent.width : 0
        visible: text !== ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: size * page.u
    }
}
