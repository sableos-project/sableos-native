import QtQuick
import "TrackpadLists.js" as TrackpadLists

// For a page that takes the arrow keys itself, with no list for them: while
// `active`, the trackpad's steps come to it as those keys. The page takes
// every one, as a step left that nothing takes leaves the app.
QtObject {
    id: root

    property bool active: false

    // As a view in TrackpadLists; what is chosen here is always in sight.
    function _trackpadReveal() {
    }
    function _want(on) {
        // qmllint disable unqualified
        const selection = typeof SableScrollOnly === "undefined" || !SableScrollOnly;
        TrackpadLists.want(root, on && selection, typeof MarathonTrackpad !== "undefined" ? MarathonTrackpad : null);
        // qmllint enable unqualified
    }

    onActiveChanged: _want(active)
    Component.onDestruction: _want(false)
}
