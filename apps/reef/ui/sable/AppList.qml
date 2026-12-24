pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0

// The apps of one of the store's lists, and the way through them by keys.
ListView {
    id: list

    property real u: 1

    signal opened(string name)

    // Down, Up, T and B: true if it was one of them.
    function keyed(event) {
        const on = currentItem && currentItem.activeFocus;
        switch (event.key) {
        case Qt.Key_Down:
            toRow(on ? currentIndex + 1 : 0);
            return true;
        case Qt.Key_Up:
            toRow(currentIndex - 1);
            return true;
        case Qt.Key_T:
            toRow(0);
            return true;
        case Qt.Key_B:
            toRow(count - 1);
            return true;
        }
        return false;
    }

    function toRow(index) {
        if (count === 0)
            return;
        currentIndex = Math.max(0, Math.min(index, count - 1));
        positionViewAtIndex(currentIndex, ListView.Contain);
        forceLayout();
        if (currentItem)
            currentItem.forceActiveFocus();
    }

    clip: true
    keyNavigationEnabled: false
    highlightMoveDuration: 80
    delegate: AppRow {
        id: row

        required property int index
        required name

        width: list.width
        u: list.u
        onClicked: list.opened(name)
        onActiveFocusChanged: if (activeFocus)
            list.currentIndex = index
    }

    VerticalScrollDecorator {}
}
