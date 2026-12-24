import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// What an episode is about, in the show's words.
SablePage {
    id: view

    property var page
    property var episode

    objectName: "notesPage"
    onStatusChanged: if (status === PageStatus.Active)
        view.forceActiveFocus()

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Up:
            flick.contentY = Math.max(0, Math.min(Math.max(0, flick.contentHeight - flick.height), flick.contentY + (event.key === Qt.Key_Down ? 1 : -1) * 90 * view.u));
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space:
            page.play(episode);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: view.u
        title: view.episode.show
        icon: "play"
        iconName: qsTr("Play")
        onIconClicked: view.page.play(view.episode)
    }
    SilicaFlickable {
        id: flick

        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: words.height + 32 * view.u
        clip: true

        Column {
            id: words

            x: 16 * view.u
            y: 12 * view.u
            width: parent.width - 2 * x
            spacing: 8 * view.u

            Text {
                width: parent.width
                text: view.episode.title
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 19 * view.u
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                text: view.page.detail(view.episode)
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * view.u
            }
            Text {
                width: parent.width
                text: view.episode.notes !== "" ? view.episode.notes : qsTr("The show says nothing about it.")
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                lineHeight: 1.15
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 16 * view.u
            }
        }
        VerticalScrollDecorator {}
    }
}
