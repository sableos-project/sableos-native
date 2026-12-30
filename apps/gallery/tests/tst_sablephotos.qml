import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import ".."
import "../sable/Days.js" as Days

// SableOS's Photos.
TestCase {
    id: suite

    name: "SablePhotos"
    when: windowShown
    visible: true
    width: 720
    height: 720

    Component {
        id: galleryApp
        GalleryApp {
            width: 720
            height: 720
        }
    }

    function photo(id, day) {
        return {
            id: id,
            path: Qt.resolvedUrl("data/photo" + (id % 3 + 1) + ".png").toString(),
            thumbnailPath: "",
            album: "Trip",
            timestamp: new Date(2026, 0, day, id).getTime()
        };
    }

    function makeApp() {
        MediaLibrary.photos = [photo(1, 2), photo(2, 3), photo(3, 3)];
        MediaLibrary.videos = [];
        MediaLibrary.albums = [
            {
                id: "Trip",
                name: "Trip",
                photoCount: 3
            }
        ];
        MediaLibrary.deleted = [];
        Navigation.launches = [];
        const app = createTemporaryObject(galleryApp, suite);
        tryVerify(() => app.pageStack.currentPage !== null && app.pageStack.currentPage.objectName === "photosPage" && !app.pageStack.busy);
        tryVerify(() => app.pageStack.currentPage.items.length === 3);
        app.pageStack.currentPage.forceActiveFocus();
        return app;
    }

    function test_byDay() {
        const rows = Days.rows([photo(3, 3), photo(2, 3), photo(1, 2)], 4);
        compare(rows.map(r => r.heading ? "day " + r.ids.length : r.cells.map(c => c.id).join()), ["day 2", "3,2", "day 1", "1"]);
        compare(rows[3].from, 2);
    }

    // A library that does not answer is not an empty one.
    function test_anUnansweredScanIsTriedAgain() {
        const app = makeApp();
        const page = app.pageStack.currentPage;
        const note = findChild(page, "empty");
        verify(!note.visible);
        MediaLibrary.photos = [];
        app.requestScan();
        tryCompare(note, "visible", true);
        compare(note.title, "Looking for photos and videos");
        app.scanExpired = true;
        compare(note.title, "Couldn't read the photos");
        const scans = MediaLibrary.scans;
        keyClick(Qt.Key_Return);
        compare(MediaLibrary.scans, scans + 1);
        app.scanExpired = true;
        mouseClick(findChild(page, "retryScan"));
        compare(MediaLibrary.scans, scans + 2);
        MediaLibrary.scanComplete(0, 0);
        tryCompare(note, "title", "No photos or videos yet");
    }

    function test_chooseAndDelete() {
        const page = makeApp().pageStack.currentPage;
        keyClick(Qt.Key_Space);
        compare(page.chosen, [3]);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Space);
        compare(page.chosen, [3, 2]);
        keyClick(Qt.Key_Escape);
        compare(page.chosen, []);
        keyClick(Qt.Key_Space);
        page.remove();
        compare(page.chosen, []);
        const remorse = findChild(page, "remorse");
        tryCompare(remorse, "visible", true);
        compare(MediaLibrary.deleted, []);
    }

    function test_albumsAndCamera() {
        const page = makeApp().pageStack.currentPage;
        const bar = findChild(page, "bar");
        bar.picked("camera");
        compare(Navigation.launches, ["camera"]);
        bar.picked("albums");
        compare(page.tab, "albums");
        compare(findChild(page, "albums").count, 1);
    }

    function test_openAPhoto() {
        const app = makeApp();
        keyClick(Qt.Key_Return);
        tryVerify(() => app.pageStack.depth === 2 && !app.pageStack.busy);
    }
}
