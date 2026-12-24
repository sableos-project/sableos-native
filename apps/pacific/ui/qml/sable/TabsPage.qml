pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../js/logic.js" as Logic
import "ui"
import "ui/Look.js" as Look

// The open tabs as a list with a small picture of each. Left and Right
// change to the private ones; X closes one, N opens one.
SablePage {
    id: page

    property var browser
    property bool showPrivate: browser ? browser.privateMode : false
    readonly property var model: showPrivate ? browser.privateTabs : browser.normalTabs
    // Made by BrowserPage ahead of its push, and gone once popped.
    property bool ownedByCaller: false
    property bool _shown: false

    objectName: "tabsPage"

    function back() {
        browser.returnFromTabs();
    }

    function openTab(id) {
        browser.switchTo(id, showPrivate);
        back();
    }

    function toRow(index) {
        list.forceLayout();
        list.currentIndex = Math.max(0, Math.min(index, list.count - 1));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
        else
            page.forceActiveFocus();
    }

    function closeTab(id) {
        const at = list.currentIndex;
        browser.close(id, showPrivate);
        toRow(at);
    }

    function kind(isPrivate) {
        showPrivate = isPrivate;
        toRow(model.indexOf(model.activeId));
    }

    function newTab(isPrivate) {
        browser.newTab(isPrivate);
        back();
    }

    function reopen() {
        if (browser.normalTabs.closedCount === 0)
            return;
        browser.reopenClosed();
        back();
    }

    function closeAll() {
        const isPrivate = showPrivate;
        Remorse.popupAction(page, qsTr("Closed all tabs"), () => page.browser.closeAll(isPrivate));
    }

    function pin(id) {
        model.setPinned(id, !JSON.parse(model.get(id)).pinned);
    }

    function tabMenu(row) {
        menu.show(row ? row.title : "", [row ? {
                icon: "tab",
                name: qsTr("Open"),
                act: () => page.openTab(row.tabId)
            } : null, row ? {
                icon: row.pinned ? "unpin" : "pin",
                name: row.pinned ? qsTr("Unpin") : qsTr("Pin"),
                key: "I",
                act: () => page.pin(row.tabId)
            } : null, row ? {
                icon: "close",
                name: qsTr("Close tab"),
                key: "X",
                act: () => page.closeTab(row.tabId)
            } : null,
            {
                icon: "add",
                name: qsTr("New tab"),
                key: "N",
                act: () => page.newTab(false)
            },
            {
                icon: "private",
                name: qsTr("New private tab"),
                key: "P",
                act: () => page.newTab(true)
            },
            browser.normalTabs.closedCount > 0 ? {
                icon: "undo",
                name: qsTr("Reopen closed tab"),
                key: "U",
                act: page.reopen
            } : null, list.count > 0 ? {
                icon: "delete",
                name: qsTr("Close all tabs"),
                act: page.closeAll
            } : null]);
    }

    keyed: event => {
        const row = list.currentItem && list.currentItem.activeFocus ? list.currentItem : null;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(row ? list.currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            toRow(list.currentIndex - 1);
            return true;
        }
        if (event.isAutoRepeat)
            return false;
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            kind(event.key === Qt.Key_Right);
            return true;
        case Qt.Key_X:
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (row)
                closeTab(row.tabId);
            return true;
        case Qt.Key_I:
            if (row)
                pin(row.tabId);
            return true;
        case Qt.Key_N:
            newTab(showPrivate);
            return true;
        case Qt.Key_P:
            newTab(true);
            return true;
        case Qt.Key_U:
            reopen();
            return true;
        case Qt.Key_T:
            toRow(0);
            return true;
        case Qt.Key_B:
            toRow(list.count - 1);
            return true;
        case Qt.Key_Menu:
            tabMenu(row);
            return true;
        }
        return false;
    }

    onStatusChanged: if (status === PageStatus.Active) {
        _shown = true;
        toRow(model.indexOf(model.activeId));
    }
    onPageContainerChanged: if (ownedByCaller && _shown && !pageContainer)
        Qt.callLater(() => page.destroy())

    TitleBar {
        id: heading

        width: parent.width
        u: page.u
        title: qsTr("Open tabs")
        icon: "add"
        iconName: qsTr("New tab")
        icon2: "menu"
        icon2Name: qsTr("More")
        onIconClicked: page.newTab(page.showPrivate)
        onIcon2Clicked: page.tabMenu(null)
    }
    TabRow {
        id: kinds

        anchors.top: heading.bottom
        width: parent.width
        u: page.u
        names: [
            {
                id: "normal",
                name: qsTr("Tabs (%1)").arg(page.browser ? page.browser.normalTabs.count : 0)
            },
            {
                id: "private",
                name: qsTr("Private (%1)").arg(page.browser ? page.browser.privateTabs.count : 0)
            }
        ]
        current: page.showPrivate ? "private" : "normal"
        onPicked: id => page.kind(id === "private")
    }
    ListView {
        id: list

        objectName: "tabsList"
        anchors {
            top: kinds.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.model
        // The page moves in it.
        keyNavigationEnabled: false
        highlightMoveDuration: 80

        delegate: ListRow {
            id: row

            required property int index
            required property int tabId
            required property string url
            required property string thumbnail
            required property bool isPrivate
            required property bool audible
            required property bool pinned
            required property var model
            readonly property bool current: tabId === page.model.activeId && page.browser.privateMode === page.showPrivate

            objectName: "tab-" + index
            width: list.width
            contentHeight: 72 * page.u
            u: page.u
            lead: 112
            tail: 52
            title: model.title || (url === "" ? qsTr("New tab") : Logic.host(url))
            detail: [pinned ? qsTr("Pinned") : "", audible ? qsTr("Playing") : "", Logic.host(url)].filter(t => t !== "").join(" · ")
            titleColor: current ? Look.accent : Look.ink
            onClicked: page.openTab(tabId)
            onMenuRequested: page.tabMenu(row)
            onActiveFocusChanged: if (activeFocus)
                list.currentIndex = index

            Rectangle {
                x: 16 * page.u
                y: (parent.height - height) / 2
                width: 84 * page.u
                height: 56 * page.u
                color: Look.heading
                border {
                    width: 1
                    color: row.current ? Look.accent : Look.outline
                }

                SableIcon {
                    anchors.centerIn: parent
                    name: row.isPrivate ? "private" : row.url === "" ? "add" : "world"
                    size: 24 * page.u
                    color: Look.muted
                }
                Image {
                    anchors {
                        fill: parent
                        margins: 1
                    }
                    source: row.isPrivate ? "" : row.thumbnail
                    fillMode: Image.PreserveAspectCrop
                    verticalAlignment: Image.AlignTop
                    asynchronous: true
                }
            }
            MouseArea {
                objectName: "closeTab"
                x: parent.width - width
                width: 52 * page.u
                height: row.contentHeight
                onClicked: page.closeTab(row.tabId)
                Accessible.role: Accessible.Button
                Accessible.name: qsTr("Close tab")
                Accessible.onPressAction: clicked(null)

                SableIcon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 20 * page.u
                    color: parent.pressed ? Look.accent : Look.muted
                }
            }
        }

        VerticalScrollDecorator {}
    }
    EmptyNote {
        u: page.u
        visible: list.count === 0
        title: page.showPrivate ? qsTr("No private tabs") : qsTr("No tabs")
        text: page.showPrivate ? qsTr("P opens one. Private tabs keep no history and no cookies.") : qsTr("N opens one.")
    }
}
