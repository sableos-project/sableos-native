pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
// The runner registers MusicLibraryManager in MarathonOS.Shell at runtime.
import MarathonOS.Shell // qmllint disable unused-imports
import Marathon.Platform 1.0
import MarathonOS.Music 1.0 as Native
import Nemo.Configuration 1.0
import "Library.js" as Library
import "Playlists.js" as Playlists
import "pages"
import "cover"
import "sable"
import "sable/Media.js" as Media

ApplicationWindow {
    id: app

    // MusicLibraryManager is registered only for apps granted storage.
    property var library: typeof MusicLibraryManager !== "undefined" ? MusicLibraryManager : null
    property var tracks: []
    // FM recordings, which the library finds with the songs.
    property var recordings: []
    property bool loaded: library === null
    readonly property bool scanning: library !== null && library.isScanning
    readonly property int artistCount: Library.artists(tracks).length
    readonly property int albumCount: Library.albums(tracks).length

    property var playlistStore: ConfigurationValue {
        key: "/apps/music/playlists"
        defaultValue: "[]"
    }
    readonly property var playlists: Playlists.parse(playlistStore.value)
    function savePlaylists(next) {
        playlistStore.value = JSON.stringify(next);
    }

    property var sessionStore: ConfigurationValue {
        key: "/apps/music/session"
        defaultValue: ""
    }
    // Keeps playback running while the app is in the background.
    property int _backgroundTask: 0
    function _holdBackground(hold) {
        if (hold && _backgroundTask === 0)
            _backgroundTask = Lifecycle.beginBackgroundTask("audio-playback", "playing music");
        else if (!hold && _backgroundTask !== 0) {
            Lifecycle.endBackgroundTask(_backgroundTask);
            _backgroundTask = 0;
        }
    }

    function saveSession() {
        if (player.currentTrack)
            sessionStore.value = JSON.stringify(player.snapshot());
    }
    function _savedSession() {
        try {
            return JSON.parse(sessionStore.value) || {};
        } catch (e) {
            return {};
        }
    }

    property Player player: Player {
        onFailed: track => Notices.show(qsTr("Can't play “%1”. The file may be missing or in an unsupported format.").arg(track ? track.title : ""))
    }

    property Native.MprisPlayer mpris: Native.MprisPlayer {
        readonly property var track: app.player.currentTrack

        active: track !== null
        playing: app.player.playing
        shuffle: app.player.shuffle
        repeatMode: app.player.repeatMode
        canGoNext: app.player.queue.length > 1
        canGoPrevious: app.player.queue.length > 1
        trackId: track ? track.id : -1
        title: track ? track.title : ""
        artist: track ? track.artist : ""
        album: track ? track.album : ""
        artUrl: app.player.artUrl
        length: app.player.duration
        position: app.player.position

        onRaiseRequested: app.activate()
        onPlayRequested: {
            if (!app.player.playing)
                app.player.toggle();
        }
        onPauseRequested: {
            if (app.player.playing)
                app.player.toggle();
        }
        onPlayPauseRequested: app.player.toggle()
        onStopRequested: app.player.media.stop()
        onNextRequested: app.player.next()
        onPreviousRequested: app.player.previous()
        onSeekRequested: position => app.player.seek(position)
        onShuffleRequested: shuffle => app.player.shuffle = shuffle
        onRepeatModeRequested: mode => app.player.repeatMode = mode
    }

    readonly property bool playerPageActive: pageStack.currentPage !== null && pageStack.currentPage.objectName === "playerPage"

    function reload() {
        if (library)
            library.loadTracksAsync();
    }

    function openPlayer() {
        if (!playerPageActive)
            pageStack.push(Qt.resolvedUrl("pages/PlayerPage.qml"), {
                music: app
            });
    }

    appId: "music"

    Component.onCompleted: {
        openRoute(typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : "");
        if (!library)
            return;
        reload();
        library.scanLibraryAsync();
    }

    Connections {
        target: app.player
        function onCurrentTrackChanged() {
            app.saveSession();
        }
        function onPlayingChanged() {
            app.saveSession();
            app._holdBackground(app.player.playing);
        }
    }

    Connections {
        target: Qt.application
        function onStateChanged() {
            if (Application.state !== Qt.ApplicationActive)
                app.saveSession();
        }
    }

    Component.onDestruction: saveSession()

    Connections {
        target: app.library
        function onTracksLoaded(list) {
            const media = Media.split(list);
            app.tracks = media.songs;
            app.recordings = media.recordings;
            if (!app.loaded && !app.player.currentTrack)
                app.player.restore(app._savedSession(), list);
            app.loaded = true;
        }
        function onLibraryChanged() {
            app.reload();
        }
    }

    NowPlayingPanel {
        id: panel
        objectName: "nowPlayingPanel"
        music: app
    }

    MusicActions {
        music: app
    }

    // Delayed: bound directly, the window's resize loops back into visibleSize.
    Binding {
        target: app
        property: "bottomMargin"
        value: panel.visibleSize
        delayed: true
    }

    // Keel's window does not clip at bottomMargin, so lists would scroll on under the panel.
    Binding {
        target: app.pageStack
        property: "clip"
        value: app.bottomMargin > 0
    }

    Binding {
        target: panel
        property: "open"
        value: app.player.currentTrack !== null && !app.playerPageActive && !app.mediaPageActive
    }

    // Sable Media (sable/): songs, FM and online radio in one app. Off, this
    // is Marathon's Music.
    property bool sable: true
    property var radio: sable ? radioComponent.createObject(app) : null
    readonly property MediaCenter center: sable ? centerComponent.createObject(app) : null
    readonly property bool mediaPageActive: pageStack.currentPage !== null && (pageStack.currentPage.objectName === "mediaPage" || pageStack.currentPage.keyed !== undefined)

    Component {
        id: radioComponent
        MediaRadio {}
    }
    Component {
        id: centerComponent
        MediaCenter {
            music: app
            radio: app.radio
            onNotice: text => Notices.show(text)
        }
    }

    // Another app opens a page of it: the Reader its audiobooks.
    function openRoute(route) {
        const top = pageStack.find(p => p.objectName === "mediaPage" && !p.stationsShown);
        if (!sable || !top || !/^\/[a-z]+$/.test(route))
            return;
        pageStack.pop(top, PageStackAction.Immediate);
        top.show(route.slice(1));
    }
    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route) {
            if (appId !== app.appId)
                return;
            app.activate();
            app.openRoute(route);
        }
    }

    cover: Component {
        MusicCover {
            track: app.player.currentTrack
            art: app.player.artUrl
            playing: app.player.playing
            progress: app.player.duration > 0 ? app.player.position / app.player.duration : 0
            onToggleRequested: app.player.toggle()
            onNextRequested: app.player.next()
        }
    }

    initialPage: sable ? mediaPage : musicPage

    Component {
        id: mediaPage
        MediaPage {
            music: app
            center: app.center
        }
    }
    Component {
        id: musicPage
        MainPage {
            music: app
        }
    }
}
