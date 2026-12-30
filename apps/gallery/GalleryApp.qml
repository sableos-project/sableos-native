pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "GalleryModel.js" as Model
import "pages"
import "cover"

ApplicationWindow {
    id: root

    property var albums: MediaLibrary.albums
    property var photos: []
    property var videos: []
    readonly property var memories: Model.memoryClusters(photos, videos, new Date())
    readonly property bool scanning: MediaLibrary.isScanning
    // scanLibraryAsync returns before the service announces its scan. Until
    // the initial scan is acknowledged, an empty array is not an empty library.
    property bool scanConfirmed: false
    property bool scanExpired: false
    property int expectedPhotos: -1
    property int expectedVideos: -1
    readonly property string loadState: Model.initialScanState(scanConfirmed, scanExpired, scanning)
    readonly property bool loading: loadState === "loading"
    readonly property bool loadError: loadState === "unavailable"

    function requestScan() {
        scanExpired = false;
        scanConfirmed = false;
        expectedPhotos = -1;
        expectedVideos = -1;
        initialScanTimeout.restart();
        MediaLibrary.scanLibraryAsync();
    }

    // A missed completion or unavailable service must not look like an empty
    // library. An active scan may legitimately take longer than this deadline.
    Timer {
        id: initialScanTimeout

        objectName: "initialScanTimeout"
        interval: 30000
        repeat: false
        onTriggered: root.scanExpired = true
    }
    // The photo open full screen, shown on the cover.
    property var viewerPhoto: null
    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""
    // The file "/image" asked for, until the library lists it.
    property string pendingUrl: ""

    function refresh() {
        photos = MediaLibrary.getAllPhotos();
        videos = MediaLibrary.getVideos();
        if (!scanConfirmed && Model.scanMatches(expectedPhotos, expectedVideos, photos.length, videos.length)) {
            scanConfirmed = true;
            initialScanTimeout.stop();
        }
        showPending();
    }

    // "/image" with {path}: that photo full screen.
    function openRoute(name, paramsJson) {
        if (name !== "/image")
            return;
        let path = "";
        try {
            path = JSON.parse(paramsJson || "{}").path || "";
        } catch (e) {}
        if (path === "")
            return;
        pendingUrl = "file://" + path;
        showPending();
    }

    function showPending() {
        const stills = photos.filter(p => !Model.isVideo(p));
        const index = stills.findIndex(p => p.path === pendingUrl);
        if (index < 0)
            return;
        pendingUrl = "";
        const first = pageStack.find(p => !pageStack.previousPage(p));
        if (pageStack.currentPage !== first)
            pageStack.pop(first, PageStackAction.Immediate);
        pageStack.push(Qt.resolvedUrl("pages/PhotoViewerPage.qml"), {
            store: root,
            photos: stills,
            currentIndex: index
        }, PageStackAction.Immediate);
    }

    // Keel Actions releases its bus name before cgroup freeze. The runner
    // calls this hook first; it also covers a pending foreground transition.
    function handleFreeze() {
        const page = pageStack.currentPage;
        if (page && typeof page.releasePlayback === "function")
            page.releasePlayback();
    }

    function deletePhoto(id) {
        MediaLibrary.deleteMedia(id);
    }

    appId: "gallery"
    cover: Component {
        GalleryCover {
            photos: root.photos
            photo: root.viewerPhoto
        }
    }
    initialPage: Component {
        GalleryPage {
            store: root
        }
    }
    Component.onCompleted: {
        requestScan();
        openRoute(route, routeParams);
        Qt.callLater(refresh);
    }

    GalleryActions {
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
            // Explicit opens can race a pending filesystem event; request a scan.
            if (root.pendingUrl !== "")
                root.requestScan();
        }
    }

    Connections {
        target: MediaLibrary
        function onScanComplete(photoCount, videoCount) {
            root.expectedPhotos = photoCount;
            root.expectedVideos = videoCount;
            root.refresh();
        }
        function onLibraryChanged() {
            root.refresh();
        }
    }
}
