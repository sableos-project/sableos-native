pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "ui"

// Messages not sent yet. Enter goes on writing, D throws one away.
SablePage {
    id: page

    property var app

    objectName: "draftsPage"
    onStatusChanged: if (status === PageStatus.Active && list.count > 0) {
        list.currentIndex = Math.max(0, list.currentIndex);
        list.forceActiveFocus();
        list.currentItem.forceActiveFocus();
    }

    function remove(key) {
        app.deleteDraft(key);
        Notices.show(qsTr("Draft deleted"));
    }

    keyed: event => {
        const item = list.currentItem;
        if (!item || [Qt.Key_D, Qt.Key_Backspace, Qt.Key_Delete].indexOf(event.key) < 0)
            return false;
        remove(item.modelData.key);
        return true;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Drafts")
    }
    SilicaListView {
        id: list

        objectName: "drafts"
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.app.drafts
        delegate: ListRow {
            id: row

            required property var modelData

            function menuItems() {
                return [
                    {
                        icon: "edit",
                        name: qsTr("Go on writing"),
                        act: () => row.clicked(null)
                    },
                    {
                        icon: "delete",
                        name: qsTr("Delete"),
                        key: "D",
                        act: () => page.remove(row.modelData.key)
                    }
                ];
            }

            objectName: "draft-" + modelData.key
            width: list.width
            u: page.u
            title: modelData.subject || qsTr("(No subject)")
            detail: modelData.to || qsTr("No recipient")
            trailing: modelData.savedAt > 0 ? Format.formatDate(new Date(modelData.savedAt), Formatter.TimepointRelative) : ""
            onClicked: page.app.compose({
                draftKey: modelData.key
            })
            onMenuRequested: page.menu.show(title, menuItems())
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: qsTr("No drafts")
    }
}
