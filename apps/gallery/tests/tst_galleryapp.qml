import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Keel.Actions 1.0
import ".."

TestCase {
    id: testCase

    name: "GalleryApp"
    when: windowShown
    visible: true
    width: 720
    height: 1440

    Component {
        id: appComponent
        GalleryApp {
            sable: false
            width: 720
            height: 1440
        }
    }

    // These collection tests are not testing anniversary memories. Keeping
    // timestamps on today's local calendar day avoids an accidental Memories
    // row when the wall clock crosses into a later year.
    function fixtureTimestamp(id) {
        const date = new Date();
        date.setHours(0, 0, 0, id);
        return date.getTime();
    }

    function photo(id, album) {
        return {
            id: id,
            path: Qt.resolvedUrl("data/photo" + (id % 3 + 1) + ".png").toString(),
            thumbnailPath: "",
            album: album,
            width: 48,
            height: 36,
            timestamp: fixtureTimestamp(id)
        };
    }

    function video(id) {
        return {
            id: id,
            path: "file:///videos/VID_" + id + ".mp4",
            thumbnailPath: "",
            timestamp: fixtureTimestamp(id)
        };
    }

    function makeApp(photos, videos, deferScan) {
        MediaLibrary.isScanning = false;
        MediaLibrary.snapshotStatus = "ready";
        MediaLibrary.snapshotReads = 0;
        MediaLibrary.photos = photos;
        MediaLibrary.videos = videos || [];
        MediaLibrary.albums = [
            {
                id: "Trip",
                name: "Trip",
                photoCount: 2
            },
            {
                id: "Camera Roll",
                name: "Camera Roll",
                photoCount: 1
            }
        ];
        MediaLibrary.deleted = [];
        const app = createTemporaryObject(appComponent, testCase);
        tryVerify(function () {
            return MediaLibrary.snapshotReads > 0 && app.photos.length === photos.length && app.videos.length === (videos || []).length;
        });
        tryVerify(function () {
            return app.pageStack.currentPage !== null;
        });
        if (!deferScan) {
            MediaLibrary.scanComplete(photos.length, (videos || []).length);
            tryVerify(() => app.scanConfirmed);
        }
        return app;
    }

    function threePhotos() {
        return [photo(1, "Trip"), photo(2, "Camera Roll"), photo(3, "Trip")];
    }

    function test_scansAndLoadsOnStart() {
        const scans = MediaLibrary.scans;
        const app = makeApp(threePhotos());
        compare(MediaLibrary.scans, scans + 1);
        compare(app.photos.length, 3);
    }

    function test_imageRouteOpensThePhotoOnceListed() {
        const app = makeApp([photo(1, "Trip")]);
        const shot = photo(2, "Screenshots");
        app.openRoute("/image", JSON.stringify({
            path: shot.path.replace("file://", "")
        }));
        compare(app.pendingUrl, shot.path);
        MediaLibrary.photos = [photo(1, "Trip"), shot];
        MediaLibrary.libraryChanged();
        tryCompare(app, "pendingUrl", "");
        tryCompare(app.pageStack, "busy", false);
        compare(app.pageStack.currentPage.photo.path, shot.path);
    }

    function test_refreshesWhenLibraryChanges() {
        const app = makeApp(threePhotos());
        MediaLibrary.photos = [photo(7, "Trip")];
        MediaLibrary.libraryChanged();
        tryVerify(() => app.photos.length === 1);
        MediaLibrary.photos = threePhotos();
        MediaLibrary.scanComplete(3, 0);
        tryVerify(() => app.photos.length === 3);
    }

    function test_burstCoalescesAndFailedReadKeepsBothLists() {
        const app = makeApp(threePhotos(), [video(2)]);
        const reads = MediaLibrary.snapshotReads;
        MediaLibrary.snapshotStatus = "unavailable";
        MediaLibrary.photos = [];
        MediaLibrary.videos = [];
        for (let i = 0; i < 40; i++)
            MediaLibrary.libraryChanged();
        tryCompare(MediaLibrary, "snapshotReads", reads + 1);
        compare(app.photos.length, 3);
        compare(app.videos.length, 1);
        MediaLibrary.photos = [photo(7, "Trip")];
        MediaLibrary.videos = [video(3)];
        MediaLibrary.snapshotStatus = "ready";
        tryCompare(MediaLibrary, "snapshotReads", reads + 2);
        tryVerify(() => app.photos.length === 1);
        compare(app.videos[0].id, 3);
    }

    function test_failedEmptyReadDoesNotConfirmZeroCounts() {
        const app = makeApp([], [], true);
        MediaLibrary.snapshotStatus = "unavailable";
        MediaLibrary.scanComplete(0, 0);
        tryVerify(() => app.snapshotFailures > 0);
        verify(!app.scanConfirmed);
        verify(!findChild(app.pageStack.currentPage, "placeholder").enabled);
        MediaLibrary.snapshotStatus = "ready";
        tryVerify(() => app.scanConfirmed);
        verify(findChild(app.pageStack.currentPage, "placeholder").enabled);
    }

    function test_permissionDenialClearsCachedLists() {
        const app = makeApp(threePhotos(), [video(2)]);
        MediaLibrary.snapshotStatus = "denied";
        MediaLibrary.libraryChanged();
        tryVerify(() => app.loadError);
        compare(app.photos.length, 0);
        compare(app.videos.length, 0);
        MediaLibrary.snapshotStatus = "ready";
    }

    function test_mainPageListsPhotosAndAlbums() {
        const app = makeApp(threePhotos());
        const list = findChild(app.pageStack.currentPage, "collections");
        tryCompare(list, "count", 3);
        verify(!findChild(app.pageStack.currentPage, "placeholder").enabled);
    }

    function test_mainPagePlaceholderWhenEmpty() {
        const app = makeApp([]);
        const list = findChild(app.pageStack.currentPage, "collections");
        compare(list.count, 0);
        verify(findChild(app.pageStack.currentPage, "placeholder").enabled);
    }

    function test_scanningShowsBusyNotEmpty() {
        const app = makeApp([], [], true);
        const page = app.pageStack.currentPage;
        verify(!MediaLibrary.isScanning);
        verify(findChild(page, "busyLabel").running);
        verify(!findChild(page, "placeholder").enabled);
        MediaLibrary.isScanning = true;
        MediaLibrary.scanComplete(0, 0);
        verify(findChild(page, "busyLabel").running);
        verify(!findChild(page, "placeholder").enabled);
        MediaLibrary.isScanning = false;
        tryVerify(() => !findChild(page, "busyLabel").running);
        verify(findChild(page, "placeholder").enabled);
        compare(findChild(page, "placeholder").text, "No photos or videos yet");
    }

    function test_idleSignalBeforeCompletionIsNotEmpty() {
        const app = makeApp([], [], true);
        const page = app.pageStack.currentPage;
        MediaLibrary.isScanning = true;
        MediaLibrary.isScanning = false;
        verify(app.loading);
        verify(!findChild(page, "placeholder").enabled);
        MediaLibrary.scanComplete(0, 0);
        tryVerify(() => !app.loading);
        verify(findChild(page, "placeholder").enabled);
    }

    function test_cachedMediaAppearsBeforeScanCompletion() {
        const app = makeApp(threePhotos(), [], true);
        const page = app.pageStack.currentPage;
        tryCompare(findChild(page, "collections"), "count", 3);
        verify(app.loading);
        verify(!findChild(page, "busyLabel").running);
        verify(!findChild(page, "placeholder").enabled);
    }

    function test_scanCountsDoNotConfirmFailedEmptyRead() {
        const app = makeApp([], [], true);
        const page = app.pageStack.currentPage;
        MediaLibrary.scanComplete(1, 1);
        verify(app.loading);
        verify(!findChild(page, "placeholder").enabled);
        MediaLibrary.photos = [photo(1, "Trip")];
        MediaLibrary.videos = [video(2)];
        MediaLibrary.libraryChanged();
        tryVerify(() => app.scanConfirmed);
        verify(!app.loading);
        compare(app.photos.length, 1);
        compare(app.videos.length, 1);
    }

    function test_unconfirmedTimeoutOffersRetryNotEmpty() {
        const app = makeApp([], [], true);
        const page = app.pageStack.currentPage;
        const timer = findChild(app, "initialScanTimeout");
        timer.stop();
        timer.triggered();
        verify(app.loadError);
        const placeholder = findChild(page, "placeholder");
        verify(placeholder.enabled);
        compare(placeholder.text, "Couldn't confirm the media library");
        const scans = MediaLibrary.scans;
        findChild(page, "retryScan").clicked();
        compare(MediaLibrary.scans, scans + 1);
        verify(app.loading);
        verify(!placeholder.enabled);
        MediaLibrary.scanComplete(0, 0);
        tryVerify(() => app.scanConfirmed);
        verify(!app.loadError);
        compare(placeholder.text, "No photos or videos yet");
    }

    function test_timeoutWhileScanningDoesNotClaimFailure() {
        const app = makeApp([], [], true);
        MediaLibrary.isScanning = true;
        const timer = findChild(app, "initialScanTimeout");
        timer.stop();
        timer.triggered();
        verify(app.loading);
        verify(!app.loadError);
        MediaLibrary.scanComplete(0, 0);
        MediaLibrary.isScanning = false;
        verify(app.loading);
        verify(!app.loadError);
        tryVerify(() => app.scanConfirmed);
        verify(!app.loading);
        verify(!app.loadError);
    }

    function test_videoGridWaitsForStartupAndStaysOpen() {
        const app = makeApp(threePhotos(), [], true);
        const page = openGrid(app, "videos");
        tryCompare(findChild(page, "grid"), "count", 0);
        verify(findChild(page, "gridBusyLabel").running);
        verify(!findChild(page, "gridPlaceholder").enabled);
        MediaLibrary.scanComplete(3, 0);
        tryVerify(() => findChild(page, "gridPlaceholder").enabled);
        compare(findChild(page, "gridPlaceholder").text, "No videos");
        compare(app.pageStack.currentPage, page);
        MediaLibrary.videos = [video(9)];
        MediaLibrary.libraryChanged();
        tryCompare(findChild(page, "grid"), "count", 1);
        verify(!findChild(page, "gridPlaceholder").enabled);
    }

    function test_albumDoesNotCloseOnTransientEmpty() {
        const app = makeApp([photo(1, "Trip")], [], true);
        app.pageStack.currentPage.open({
            kind: "album",
            albumId: "Trip",
            name: "Trip"
        });
        tryCompare(app.pageStack, "busy", false);
        compare(app.pageStack.depth, 2);
        const page = app.pageStack.currentPage;
        MediaLibrary.photos = [];
        MediaLibrary.libraryChanged();
        tryCompare(findChild(page, "grid"), "count", 0);
        verify(findChild(page, "gridBusyLabel").running);
        compare(app.pageStack.depth, 2);
        MediaLibrary.photos = [photo(1, "Trip")];
        MediaLibrary.scanComplete(1, 0);
        tryCompare(findChild(page, "grid"), "count", 1);
        compare(app.pageStack.depth, 2);
    }

    function test_videoAppearsBeforeThumbnail() {
        const app = makeApp(threePhotos(), [video(2)]);
        app.pageStack.currentPage.open({
            kind: "videos"
        });
        tryCompare(app.pageStack, "busy", false);
        const grid = findChild(app.pageStack.currentPage, "grid");
        tryCompare(grid, "count", 1);
        tryVerify(() => grid.itemAtIndex(0) !== null);
        compare(grid.itemAtIndex(0).source.toString(), "");
        verify(findChild(grid.itemAtIndex(0), "videoMark").visible);
        const item = video(2);
        item.thumbnailPath = Qt.resolvedUrl("data/photo1.png").toString();
        MediaLibrary.videos = [item];
        MediaLibrary.libraryChanged();
        tryVerify(() => grid.itemAtIndex(0) !== null && grid.itemAtIndex(0).source.toString() === item.thumbnailPath);
    }

    function test_rowsLeadWithTheItemCount() {
        const app = makeApp(threePhotos(), [video(2)]);
        const list = findChild(app.pageStack.currentPage, "collections");
        tryCompare(list, "count", 4);
        tryVerify(() => list.itemAtIndex(1) !== null);
        compare(findChild(list.itemAtIndex(0), "rowCount").text, "4");
        compare(findChild(list.itemAtIndex(1), "rowCount").text, "1");
    }

    function test_openingAlbumShowsItsPhotos() {
        const app = makeApp(threePhotos());
        app.pageStack.currentPage.open({
            kind: "album",
            albumId: "Trip",
            name: "Trip"
        });
        tryCompare(app.pageStack, "busy", false);
        const page = app.pageStack.currentPage;
        compare(page.title, "Trip");
        compare(page.photos.map(p => p.id), [1, 3]);
        tryCompare(findChild(page, "grid"), "count", 2);
    }

    function test_searchFiltersAllPhotos() {
        const app = makeApp(threePhotos());
        app.pageStack.currentPage.open({
            kind: "all"
        });
        tryCompare(app.pageStack, "busy", false);
        const page = app.pageStack.currentPage;
        findChild(page, "searchAction").clicked();
        verify(page.searching);
        const field = findChild(page, "searchField");
        verify(field.visible);
        field.text = "camera";
        compare(page.shown.map(p => p.id), [2]);
        tryCompare(findChild(page, "grid"), "count", 1);
        findChild(page, "searchAction").clicked();
        compare(page.shown.length, 3);
    }

    function test_tappingThumbnailOpensViewerAtIt() {
        const app = makeApp(threePhotos());
        app.pageStack.currentPage.open({
            kind: "all"
        });
        tryCompare(app.pageStack, "busy", false);
        const grid = findChild(app.pageStack.currentPage, "grid");
        tryCompare(grid, "count", 3);
        const second = grid.itemAtIndex(1);
        mouseClick(second);
        tryCompare(app.pageStack, "busy", false);
        const viewer = app.pageStack.currentPage;
        compare(viewer.currentIndex, 1);
        compare(viewer.photo.id, 2);
        compare(app.viewerPhoto.id, 2);
    }

    function test_showActionOpensViewer() {
        const app = makeApp(threePhotos());
        tryCompare(app.pageStack, "busy", false);
        const call = KeelActions.invoke("photos.show", {
            id: 3
        });
        verify(call.succeeded, call.errorMessage);
        tryCompare(app.pageStack, "busy", false);
        compare(app.pageStack.depth, 2);
        compare(app.viewerPhoto.id, 3);
    }

    function test_closingViewerClearsCoverPhoto() {
        const app = makeApp(threePhotos());
        app.pageStack.push(Qt.resolvedUrl("../pages/PhotoViewerPage.qml"), {
            store: app,
            photos: app.photos,
            currentIndex: 0
        });
        tryCompare(app.pageStack, "busy", false);
        compare(app.viewerPhoto.id, 1);
        app.pageStack.pop();
        tryCompare(app.pageStack, "busy", false);
        tryCompare(app, "viewerPhoto", null);
    }

    function test_deletingLastAlbumPhotoReturnsToMain() {
        const app = makeApp([photo(1, "Trip"), photo(2, "Camera Roll")]);
        app.pageStack.currentPage.open({
            kind: "album",
            albumId: "Camera Roll",
            name: "Camera Roll"
        });
        tryCompare(app.pageStack, "busy", false);
        compare(app.pageStack.depth, 2);
        app.deletePhoto(2);
        compare(MediaLibrary.deleted, [2]);
        tryCompare(app.pageStack, "depth", 1);
    }

    function openGrid(app, kind) {
        app.pageStack.currentPage.open({
            kind: kind
        });
        tryCompare(app.pageStack, "busy", false);
        return app.pageStack.currentPage;
    }

    function test_mainPageHasAVideosRow() {
        const app = makeApp(threePhotos(), [video(2)]);
        const list = findChild(app.pageStack.currentPage, "collections");
        tryCompare(list, "count", 4);
        compare(app.pageStack.currentPage.rowTitle(list.model[0]), "Photos & videos");
        compare(app.pageStack.currentPage.rowDetail(list.model[0]), "3 photos · 1 video");
        compare(app.pageStack.currentPage.rowTitle(list.model[1]), "Videos");
        compare(app.pageStack.currentPage.rowDetail(list.model[1]), "1 video");
    }

    function test_photosGridIncludesVideosNewestFirst() {
        const app = makeApp(threePhotos(), [video(2)]);
        const page = openGrid(app, "all");
        compare(page.shown.map(m => m.id), [3, 2, 2, 1]);
        verify(findChild(page, "grid"));
        tryCompare(findChild(page, "grid"), "count", 4);
    }

    function test_videosGridShowsOnlyVideos() {
        const app = makeApp(threePhotos(), [video(4), video(5)]);
        const page = openGrid(app, "videos");
        compare(page.shown.map(m => m.id), [4, 5]);
    }

    function test_tappingAVideoPlaysIt() {
        const app = makeApp(threePhotos(), [video(9)]);
        const grid = findChild(openGrid(app, "all"), "grid");
        tryCompare(grid, "count", 4);
        mouseClick(grid.itemAtIndex(0));
        tryCompare(app.pageStack, "busy", false);
        const player = app.pageStack.currentPage;
        compare(player.video.id, 9);
        compare(String(findChild(player, "player").source), "", "do not load a decoder until Play");
        verify(findChild(player, "playButton").visible);
        verify(findChild(player, "positionSlider").visible);
    }

    function test_longPressDeletesWithRemorse() {
        const app = makeApp(threePhotos());
        const grid = findChild(openGrid(app, "all"), "grid");
        tryCompare(grid, "count", 3);
        tryVerify(() => grid.itemAtIndex(0) !== null);
        const item = grid.itemAtIndex(0);
        const id = grid.model[0].id;
        item.openMenu();
        tryVerify(() => findChild(item, "deleteAction") !== null);
        findChild(item, "deleteAction").clicked();
        item.closeMenu();
        compare(MediaLibrary.deleted, [], "nothing deleted during the countdown");
        tryCompare(MediaLibrary, "deleted", [id], 8000);
        tryCompare(grid, "count", 2);
    }

    function test_videoThumbnailsAreMarked() {
        const withThumb = video(9);
        withThumb.thumbnailPath = Qt.resolvedUrl("data/photo1.png").toString();
        const app = makeApp(threePhotos(), [withThumb, video(2)]);
        const grid = findChild(openGrid(app, "videos"), "grid");
        tryCompare(grid, "count", 2);
        tryVerify(() => grid.itemAtIndex(1) !== null);
        verify(findChild(grid.itemAtIndex(0), "videoMark").visible);
        compare(grid.itemAtIndex(0).source.toString(), withThumb.thumbnailPath);
        compare(grid.itemAtIndex(1).source.toString(), "");
        verify(findChild(grid.itemAtIndex(1), "videoMark").visible, "A video without a thumbnail must remain identifiable");
    }

    function test_tappingAPhotoBesideVideosOpensThatPhoto() {
        const app = makeApp(threePhotos(), [video(9)]);
        const grid = findChild(openGrid(app, "all"), "grid");
        tryCompare(grid, "count", 4);
        mouseClick(grid.itemAtIndex(2));
        tryCompare(app.pageStack, "busy", false);
        const viewer = app.pageStack.currentPage;
        compare(viewer.photos.length, 3);
        compare(viewer.photo.id, 2);
    }

    function test_deletingAVideoFromThePlayer() {
        const app = makeApp(threePhotos(), [video(9)]);
        app.pageStack.push(Qt.resolvedUrl("../pages/VideoPlayerPage.qml"), {
            store: app,
            video: app.videos[0]
        });
        tryCompare(app.pageStack, "busy", false);
        const player = app.pageStack.currentPage;
        findChild(player, "deleteAction").clicked();
        findChild(player, "remorse").trigger();
        compare(MediaLibrary.deleted, [9]);
        tryCompare(app.pageStack, "depth", 1);
        tryVerify(() => app.videos.length === 0);
    }

    function openClip() {
        const app = makeApp(threePhotos());
        const clip = {
            id: 1,
            path: Qt.resolvedUrl("data/clip.mp4").toString(),
            timestamp: 0,
            width: 0,
            height: 0,
            album: "",
            thumbnailPath: ""
        };
        app.pageStack.push(Qt.resolvedUrl("../pages/VideoPlayerPage.qml"), {
            store: app,
            video: clip
        });
        tryCompare(app.pageStack, "busy", false);
        return {
            app: app,
            page: app.pageStack.currentPage,
            player: findChild(app.pageStack.currentPage, "player")
        };
    }

    function test_playerPlaysAndPauses() {
        const t = openClip();
        const page = t.page;
        mouseClick(findChild(page, "playButton"));
        tryVerify(function () {
            return page.playing;
        }, 5000);
        tryVerify(function () {
            return findChild(page, "player").position > 0;
        }, 5000);
        compare(findChild(page, "player").duration, 2000);
        mouseClick(findChild(page, "playButton"));
        tryVerify(function () {
            return !page.playing;
        });
        verify(String(t.player.source).endsWith("/data/clip.mp4"));
        mouseClick(findChild(page, "playButton"));
        tryVerify(() => page.playing);
    }

    function test_playerReleasesAtEnd() {
        const t = openClip();
        t.page.toggle();
        tryVerify(() => t.page.playing, 5000);
        tryVerify(() => String(t.player.source) === "", 5000);
        // A cleared source is an empty URL, not a loaded media file.
        compare(String(t.player.source), "");
        verify(!t.page.playing);
        t.page.toggle();
        tryVerify(() => t.page.playing, 5000);
    }

    function test_playerReleasesBeforeFreeze() {
        const t = openClip();
        t.page.toggle();
        tryVerify(() => t.page.playing, 5000);
        t.app.handleFreeze();
        compare(String(t.player.source), "");
        verify(!t.page.playing);
        t.app.handleFreeze();
        compare(String(t.player.source), "");
    }

    function test_playerReleasesWhenCovered() {
        const t = openClip();
        t.page.toggle();
        tryVerify(() => t.page.playing, 5000);
        findChild(t.page, "detailsAction").clicked();
        tryCompare(t.app.pageStack, "busy", false);
        compare(String(t.player.source), "");
        verify(!t.page.playing);
        t.app.pageStack.pop();
        tryCompare(t.app.pageStack, "busy", false);
        compare(String(t.player.source), "", "do not automatically resume");
    }
}
