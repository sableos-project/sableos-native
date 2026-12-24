.pragma library

// What a file is and what is said of it.

const TEXT = ["application/json", "application/xml", "application/x-yaml", "application/toml", "application/x-sh", "application/javascript"];

function isText(mime) {
    return mime.startsWith("text/") || TEXT.indexOf(mime) >= 0;
}

function icon(entry) {
    const mime = entry.mimeType;
    if (entry.isDir)
        return "folder";
    if (mime.startsWith("image/"))
        return "picture";
    if (mime.startsWith("video/"))
        return "video";
    if (mime.startsWith("audio/"))
        return "music";
    if (mime === "application/pdf")
        return "pdf";
    if (/epub|mobi|comicbook|x-cb[rz]/.test(mime))
        return "book";
    if (/zip|x-tar|gzip|7z|rar/.test(mime))
        return "zip";
    return isText(mime) || /document|msword|sheet|excel|presentation|powerpoint/.test(mime) ? "document" : "file";
}

function placeIcon(place) {
    return place.removable ? "card" : ({
            downloads: "download",
            documents: "document",
            pictures: "picture",
            music: "music",
            videos: "video",
            camera: "camera"
        })[place.id] || "folder";
}

function placeName(place) {
    return ({
            downloads: qsTr("Downloads"),
            documents: qsTr("Documents"),
            pictures: qsTr("Photos"),
            music: qsTr("Music"),
            videos: qsTr("Videos"),
            camera: qsTr("Camera")
        })[place.id] || place.id;
}

function dayText(ms, now) {
    const at = new Date(ms);
    const days = Math.round((new Date(now.getFullYear(), now.getMonth(), now.getDate()) - new Date(at.getFullYear(), at.getMonth(), at.getDate())) / 86400000);
    if (days === 0)
        return qsTr("today");
    if (days === 1)
        return qsTr("yesterday");
    if (days > 1 && days < 7)
        return Qt.locale().standaloneDayName(at.getDay());
    return Qt.formatDate(at, at.getFullYear() === now.getFullYear() ? "d MMM" : "d MMM yyyy");
}

// "~/Documents/Trips", for where a found file is.
function folderOf(path) {
    return path.slice(0, path.lastIndexOf("/")).replace(/^\/home\/[^/]+/, "~");
}

function countText(n) {
    return n === 0 ? qsTr("Empty") : n === 1 ? qsTr("1 file") : qsTr("%1 files").arg(n);
}
