import QtQuick
import Sailfish.Silica 1.0
import "ui"
import "ui/Look.js" as Look

// A page of Settings: a title, rows (RowList), and Back and More under them.
SablePage {
    id: page

    property string title
    property string note
    property alias rows: list.rows
    property alias list: list
    property alias over: over.data
    // [{ icon, name, act, key }]; with none there is no More.
    property var more: []
    // Takes a key the page has no use for.
    property var pressed: null
    // What is said where there are no rows.
    property string emptyTitle
    property string emptyText

    function showMore() {
        if (more.filter(i => i).length > 0)
            menu.show(title, more);
    }

    // The sheet and the menu, then a row's choices.
    function closeOver() {
        if (sheet.open)
            sheet.answer(false);
        else if (menu.open)
            menu.close();
        else
            return list.back();
        return true;
    }

    onStatusChanged: if (status === PageStatus.Active && !menu.open && !sheet.open)
        list.focusRow(list.currentIndex)

    keyed: event => {
        if (event.key === Qt.Key_Menu) {
            showMore();
            return true;
        }
        if ((event.key === Qt.Key_Escape || event.key === Qt.Key_Back) && list.back())
            return true;
        const item = more.find(i => i && i.key && i.key === event.text.toUpperCase());
        if (item && !event.isAutoRepeat && !(event.modifiers & Qt.ControlModifier)) {
            item.act();
            return true;
        }
        return pressed ? pressed(event) : false;
    }

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: page.title
        note: page.note
    }
    // Between the title and the rows: tabs.
    Column {
        id: over

        anchors.top: heading.bottom
        width: parent.width
    }
    RowList {
        id: list

        objectName: "rows"
        anchors {
            top: over.bottom
            bottom: bar.top
        }
        width: parent.width
        u: page.u
        currentIndex: 0
    }
    Item {
        anchors.fill: list

        EmptyNote {
            u: page.u
            visible: list.count === 0 && page.emptyTitle !== ""
            title: page.emptyTitle
            text: page.emptyText
        }
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "back",
                icon: "previous",
                name: qsTr("Back")
            },
            {
                id: "more",
                icon: "menu",
                name: qsTr("More"),
                off: page.more.filter(i => i).length === 0
            }
        ]
        onPicked: id => id === "back" ? pageStack.pop() : page.showMore()
    }
}
