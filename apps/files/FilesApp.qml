pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Files 1.0
import "pages"
import "sable"

ApplicationWindow {
    id: root

    // SableOS's pages (sable/); Marathon's own without.
    property bool sable: true

    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""

    // "/folder" with {path} (a folder another app opens), or "downloads".
    function openRoute(name, paramsJson) {
        let path = "";
        if (name === "/folder") {
            try {
                path = JSON.parse(paramsJson || "{}").path || "";
            } catch (e) {}
        } else if (name === "downloads") {
            const downloads = placeList.places().find(p => p.id === "downloads");
            path = downloads ? downloads.path : "";
        }
        if (path === "")
            return;
        const first = pageStack.find(p => !pageStack.previousPage(p));
        if (pageStack.currentPage !== first)
            pageStack.pop(first, PageStackAction.Immediate);
        pageStack.push(Qt.resolvedUrl(sable ? "sable/FolderPage.qml" : "pages/FolderPage.qml"), {
            folder: path,
            shelf: shelfStore
        }, PageStackAction.Immediate);
    }

    appId: "files"
    initialPage: sable ? sableFiles : marathonPlaces
    Component.onCompleted: openRoute(route, routeParams)

    Component {
        id: sableFiles

        HomePage {
            shelf: shelfStore
        }
    }
    Component {
        id: marathonPlaces

        PlacesPage {
            shelf: shelfStore
        }
    }

    FolderModel {
        id: placeList
    }

    Shelf {
        id: shelfStore
    }

    FilesActions {
        store: root
    }

    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId !== root.appId)
                return;
            root.activate();
            root.openRoute(route, JSON.stringify(params || {}));
        }
    }
}
