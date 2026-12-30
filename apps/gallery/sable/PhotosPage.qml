pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Sailfish.Share 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../GalleryModel.js" as Model
import "Days.js" as Days
import "ui"
import "ui/Look.js" as Look

// Photos: every picture and video by day, or the albums. Holding one, or
// Space on it, starts choosing; what is chosen is shared or deleted.
SablePage {
    id: page

    property var store
    property string tab: "photos"
    readonly property bool photosTab: tab === "photos"
    readonly property var items: Model.merged(store.photos, store.videos)
    readonly property int columns: Math.max(4, Math.floor(width / (110 * u)))
    readonly property var rows: Days.rows(items, columns)
    // The ids chosen; choosing while there is one.
    property var chosen: []
    readonly property bool choosing: chosen.length > 0
    // The library did not answer, which does not mean that it is empty.
    readonly property bool unread: store.loadError && items.length === 0
    // Where the keys are, as an index into `items`.
    property int at: 0

    objectName: "photosPage"

    function dayName(date) {
        const today = new Date();
        const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1);
        if (date.toDateString() === today.toDateString())
            return qsTr("Today");
        if (date.toDateString() === yesterday.toDateString())
            return qsTr("Yesterday");
        return date.toLocaleDateString(Qt.locale(), Locale.LongFormat);
    }

    function toggle(id) {
        chosen = chosen.indexOf(id) >= 0 ? chosen.filter(c => c !== id) : chosen.concat([id]);
    }

    function open(item) {
        if (choosing)
            return toggle(item.id);
        if (Model.isVideo(item))
            return pageStack.push(Qt.resolvedUrl("../pages/VideoPlayerPage.qml"), {
                store: page.store,
                video: item
            });
        const stills = items.filter(p => !Model.isVideo(p));
        pageStack.push(Qt.resolvedUrl("../pages/PhotoViewerPage.qml"), {
            store: page.store,
            photos: stills,
            currentIndex: stills.indexOf(item)
        });
    }

    function remove() {
        const ids = chosen;
        const store = page.store;
        chosen = [];
        remorse.execute(ids.length === 1 ? qsTr("Deleting") : qsTr("Deleting %1").arg(ids.length), () => ids.forEach(id => store.deletePhoto(id)));
    }

    function openAlbum(album) {
        pageStack.push(Qt.resolvedUrl("../pages/PhotoGridPage.qml"), {
            store: page.store,
            kind: "album",
            albumId: album.id,
            title: album.name
        });
    }

    function mainMenu() {
        menu.show("", [choosing ? {
                icon: "check",
                name: qsTr("Select all"),
                act: () => chosen = items.map(i => i.id)
            } : null, choosing ? {
                icon: "close",
                name: qsTr("Done"),
                act: () => chosen = []
            } : null, !choosing && photosTab && items.length > 0 ? {
                icon: "check",
                name: qsTr("Select"),
                act: () => chosen = [items[at].id]
            } : null, store.loadError ? {
                icon: "refresh",
                name: qsTr("Try again"),
                act: () => store.requestScan()
            } : null,
            {
                icon: "camera",
                name: qsTr("Camera"),
                act: () => Navigation.launchApp("camera")
            }
        ]);
    }

    function move(by) {
        if (items.length === 0)
            return;
        at = Math.max(0, Math.min(items.length - 1, at + by));
        const row = rows.findIndex(r => r.cells && at >= r.from && at < r.from + r.cells.length);
        list.positionViewAtIndex(row, ListView.Contain);
    }

    onItemsChanged: {
        at = Math.max(0, Math.min(items.length - 1, at));
        chosen = chosen.filter(id => items.some(i => i.id === id));
    }

    // Back ends choosing before it leaves.
    function closeOver() {
        if (menu.open)
            menu.close();
        else if (choosing)
            chosen = [];
        else
            return false;
        return true;
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Menu:
            mainMenu();
            return true;
        case Qt.Key_Escape:
            if (!choosing)
                return false;
            chosen = [];
            return true;
        }
        if (unread && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            store.requestScan();
            return true;
        }
        if (!photosTab || items.length === 0)
            return false;
        switch (event.key) {
        case Qt.Key_Left:
            move(-1);
            return true;
        case Qt.Key_Right:
            move(1);
            return true;
        case Qt.Key_Up:
            move(-columns);
            return true;
        case Qt.Key_Down:
            move(columns);
            return true;
        case Qt.Key_Space:
            toggle(items[at].id);
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            open(items[at]);
            return true;
        case Qt.Key_Backspace:
        case Qt.Key_Delete:
            if (event.isAutoRepeat || !choosing)
                return false;
            remove();
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.choosing ? qsTr("%1 selected").arg(page.chosen.length) : page.photosTab ? qsTr("Photos") : qsTr("Albums")
    }

    Item {
        anchors {
            top: title.bottom
            bottom: bar.top
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "days"
            anchors.fill: parent
            visible: page.photosTab
            model: page.rows

            delegate: Item {
                id: line

                required property var modelData
                readonly property bool heading: modelData.heading === true

                width: list.width
                height: heading ? 34 * page.u : width / page.columns

                Text {
                    x: 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    visible: line.heading
                    text: line.heading ? page.dayName(line.modelData.date) : ""
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * page.u
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    visible: line.heading
                    text: !line.heading ? "" : page.choosing ? qsTr("Select day") : line.modelData.ids.length
                    color: Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: 14 * page.u

                    MouseArea {
                        objectName: "selectDay"
                        anchors.fill: parent
                        anchors.margins: -10 * page.u
                        enabled: line.heading && page.choosing
                        onClicked: page.chosen = page.chosen.filter(id => line.modelData.ids.indexOf(id) < 0).concat(line.modelData.ids)
                    }
                }

                Row {
                    visible: !line.heading

                    Repeater {
                        model: line.heading ? [] : line.modelData.cells

                        MouseArea {
                            id: cell

                            required property var modelData
                            required property int index
                            readonly property int number: line.modelData.from + index
                            readonly property bool picked: page.chosen.indexOf(modelData.id) >= 0

                            objectName: "photo" + modelData.id
                            width: list.width / page.columns
                            height: width
                            Accessible.role: Accessible.Button
                            Accessible.name: Model.fileName(modelData)
                            Accessible.checked: picked
                            Accessible.onPressAction: clicked(null)
                            onClicked: {
                                page.at = number;
                                page.open(modelData);
                            }
                            onPressAndHold: {
                                page.at = number;
                                page.toggle(modelData.id);
                            }

                            Image {
                                anchors.fill: parent
                                anchors.margins: page.u
                                source: cell.modelData.thumbnailPath || (Model.isVideo(cell.modelData) ? "" : cell.modelData.path)
                                sourceSize.width: width
                                sourceSize.height: height
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                clip: true
                            }
                            SableIcon {
                                anchors {
                                    left: parent.left
                                    bottom: parent.bottom
                                    margins: 6 * page.u
                                }
                                visible: Model.isVideo(cell.modelData)
                                name: "video"
                                size: 18 * page.u
                                color: Look.ink
                            }
                            Rectangle {
                                anchors.fill: parent
                                color: "transparent"
                                border.width: 3 * page.u
                                border.color: Look.accent
                                visible: cell.picked || (page.at === cell.number && !page.choosing)
                            }
                            Rectangle {
                                anchors {
                                    right: parent.right
                                    top: parent.top
                                    margins: 5 * page.u
                                }
                                width: 20 * page.u
                                height: width
                                color: Look.accent
                                visible: cell.picked

                                SableIcon {
                                    anchors.centerIn: parent
                                    name: "check"
                                    size: 15 * page.u
                                    color: Look.black
                                }
                            }
                        }
                    }
                }
            }

            VerticalScrollDecorator {}
        }

        SilicaListView {
            id: albums

            objectName: "albums"
            anchors.fill: parent
            visible: !page.photosTab
            model: page.store.albums

            delegate: ListRow {
                required property var modelData

                width: albums.width
                u: page.u
                icon: "folder"
                title: modelData.name
                trailing: modelData.photoCount
                onClicked: page.openAlbum(modelData)
            }
        }

        EmptyNote {
            u: page.u
            visible: (page.photosTab ? page.items : page.store.albums).length === 0
            title: page.store.loading ? qsTr("Looking for photos and videos") : page.store.loadError ? qsTr("Couldn't read the photos") : page.photosTab ? qsTr("No photos or videos yet") : qsTr("No albums yet")
            text: page.store.loading ? "" : page.store.loadError ? qsTr("Press here to try again.") : qsTr("Take photos with Camera, or copy images into your Pictures folder.")
        }
        MouseArea {
            objectName: "retryScan"
            anchors.fill: parent
            visible: page.unread
            onClicked: page.store.requestScan()
        }
    }

    RemorsePopup {
        id: remorse

        objectName: "remorse"
    }
    ShareAction {
        id: share

        mimeType: "image/*"
        title: qsTr("Share")
        resources: page.items.filter(i => page.chosen.indexOf(i.id) >= 0).map(i => i.path)
    }

    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: page.choosing ? [
            {
                id: "delete",
                icon: "delete",
                name: qsTr("Delete")
            },
            {
                id: "share",
                icon: "share",
                name: qsTr("Share"),
                main: true,
                off: !KeelShareService.available()
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ] : [
            {
                id: "photos",
                icon: "photo",
                name: qsTr("Photos"),
                on: page.photosTab
            },
            {
                id: "camera",
                icon: "camera",
                name: qsTr("Camera"),
                main: true
            },
            {
                id: "albums",
                icon: "folder",
                name: qsTr("Albums"),
                on: !page.photosTab
            },
            {
                id: "menu",
                icon: "menu",
                name: qsTr("More")
            }
        ]
        onPicked: id => {
            if (id === "delete")
                page.remove();
            else if (id === "share")
                share.trigger();
            else if (id === "camera")
                Navigation.launchApp("camera");
            else if (id === "menu")
                page.mainMenu();
            else
                page.tab = id;
        }
    }
}
