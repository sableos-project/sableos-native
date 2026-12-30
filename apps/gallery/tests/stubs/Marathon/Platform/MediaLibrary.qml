pragma Singleton
import QtQml

QtObject {
    property var albums: []
    property bool isScanning: false
    property var photos: []
    property var videos: []
    property var deleted: []
    property int scans: 0
    property int snapshotReads: 0
    property string snapshotStatus: "ready"

    signal scanComplete(int photoCount, int videoCount)
    signal libraryChanged

    function scanLibraryAsync() {
        scans++;
    }
    function getMediaSnapshot() {
        snapshotReads++;
        if (snapshotStatus !== "ready")
            return {
                status: snapshotStatus
            };
        return {
            status: "ready",
            photos: photos,
            videos: videos
        };
    }
    function getAllPhotos() {
        return photos;
    }
    function getVideos() {
        return videos;
    }
    function deleteMedia(id) {
        deleted = deleted.concat([id]);
        photos = photos.filter(p => p.id !== id);
        videos = videos.filter(v => v.id !== id);
        libraryChanged();
    }
}
