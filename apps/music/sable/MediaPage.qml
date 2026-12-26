pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "../Library.js" as Library
import "../Playlists.js" as Playlists
import "Look.js" as Look
import "Media.js" as Media
import "ui"

// Media: songs, FM and online radio in one app, each on a page of its own.
// The square screen shows a header, the pages' names, the page, what is
// playing and five actions; the keyboard does all of it too.
Page {
    id: page

    property var music
    property var center
    readonly property var radio: center.radio
    readonly property real u: units.u

    property string tab: "songs"
    // The FM stations: a page of its own, so Back returns to the dial.
    property bool stationsShown: false
    property string stationFilter: "all" // "all" | "starred" | "presets"
    property string query

    readonly property bool dialShown: tab === "fm" && !stationsShown
    readonly property bool searchable: tab === "songs" || tab === "radio" || shows
    // Podcasts and audiobooks: found, followed and opened the same way.
    readonly property bool shows: tab === "podcasts" || tab === "books"

    readonly property var tabs: [
        {
            id: "songs",
            name: qsTr("Songs")
        },
        {
            id: "albums",
            name: qsTr("Albums")
        },
        {
            id: "lists",
            name: qsTr("Lists")
        },
        {
            id: "starred",
            name: qsTr("Favourites")
        },
        {
            id: "fm",
            name: qsTr("FM"),
            needsTuner: true
        },
        {
            id: "radio",
            name: qsTr("Online radio")
        },
        {
            id: "podcasts",
            name: qsTr("Podcasts")
        },
        {
            id: "books",
            name: qsTr("Audiobooks")
        },
        {
            id: "recordings",
            name: qsTr("Recordings"),
            needsTuner: true
        }
    ].filter(t => !t.needsTuner || !radio.loaded || radio.tuner)

    ScreenUnits {
        id: units

        across: page.width
        down: page.height
    }

    // Which audiobooks are shown, and how they lie.
    property string shelfOrder: "heard"
    readonly property var shelfOrders: [
        {
            id: "heard",
            icon: "history",
            name: qsTr("Heard last")
        },
        {
            id: "begun",
            icon: "headphones",
            name: qsTr("Begun")
        },
        {
            id: "title",
            icon: "sort",
            name: qsTr("By title")
        },
        {
            id: "author",
            icon: "person",
            name: qsTr("By author")
        },
        {
            id: "finished",
            icon: "check",
            name: qsTr("Finished")
        }
    ]

    function openShelfMenu() {
        sideMenu.show(qsTr("Audiobooks"), shelfOrders.map(o => ({
                    icon: o.id === shelfOrder ? "check" : o.icon,
                    name: o.name,
                    act: () => shelfOrder = o.id
                })).concat(center.podcasts.track ? center.podcasts.menuItems(sideMenu, center.podcasts.track.podcast.feed) : [], [
            {
                icon: "equalizer",
                name: qsTr("Sound"),
                act: openSound
            }
        ]));
    }

    objectName: "mediaPage"
    // The lists take the trackpad themselves; the radio has none.
    TrackpadSteps {
        active: page.status === PageStatus.Active && page.tab === "fm" && !page.stationsShown
    }
    allowedOrientations: Orientation.All
    // The Dial button is the way back; the arrow would lie over the title.
    showNavigationIndicator: false

    function show(id) {
        if (tabs.some(t => t.id === id))
            tab = id;
    }

    onTabChanged: {
        query = "";
        search.focus = false;
        _found = [];
        if (tab === "starred")
            center.reloadStars();
        else if (tab === "podcasts" || tab === "books")
            center.podcasts.refresh(false);
    }

    function _wrap(kind, items) {
        return items.map(item => ({
                    kind: kind,
                    item: item
                }));
    }

    property var _found: []
    property bool _finding: false
    property string _problem
    readonly property var rows: {
        switch (tab) {
        case "songs":
            return _wrap("song", query.trim() !== "" ? Library.search(music.tracks, query) : Library.songs(music.tracks));
        case "albums":
            return _wrap("album", Library.albums(music.tracks));
        case "lists":
            return _wrap("playlist", music.playlists);
        case "starred":
            return center.starRows();
        case "fm":
            return _wrap("station", !stationsShown ? [] : stationFilter === "starred" ? center.fmStations.filter(s => center.isStarred("station", s)) : stationFilter === "presets" ? _presetStations() : center.fmStations);
        case "radio":
            return _wrap("station", query.trim().length > 1 ? _found : Media.unique(center.recents.concat(center.nearby)));
        case "podcasts":
            return _wrap("show", query.trim().length > 1 ? _found : _shows());
        case "books":
            return query.trim().length > 1 ? _wrap("show", _found) : _wrap("show", Media.shelf(center.podcasts.books, shelfOrder)).concat(center.podcasts.loaded && shelfOrder !== "finished" ? _wrap("add", [
                {
                    name: qsTr("Add from another folder")
                }
            ]) : []);
        case "recordings":
            return _wrap("recording", music.recordings);
        }
        return [];
    }

    function _shows() {
        const podcasts = center.podcasts;
        return podcasts.fresh === 0 ? podcasts.shows : [
            {
                feed: "",
                name: qsTr("New episodes"),
                new: podcasts.fresh
            }
        ].concat(podcasts.shows);
    }

    function _presetStations() {
        const out = [];
        for (let n = 1; n <= 9; ++n) {
            const khz = center.presets[n];
            if (khz)
                out.push(center.fmStations.find(s => Media.khz(s) === khz) || {
                    id: Media.FM + khz,
                    name: Media.mhz(khz) + " FM",
                    call: "",
                    tags: ""
                });
        }
        return out;
    }

    onQueryChanged: if (tab === "radio" || shows) {
        _finding = query.trim().length > 1;
        findLater.restart();
    }
    Timer {
        id: findLater

        interval: 350
        onTriggered: {
            const asked = page.query;
            const book = page.tab === "books";
            if (page.shows && asked.trim().length > 1) {
                const podcasts = page.center.podcasts;
                const mine = book ? podcasts.books.filter(b => (b.name + " " + b.author).toLowerCase().includes(asked.trim().toLowerCase())) : [];
                (book ? podcasts.searchBooks : podcasts.search)(asked, (list, problem) => {
                    if (asked !== page.query)
                        return;
                    page._found = mine.concat(list.filter(s => !mine.some(m => m.feed === s.feed)).map(s => podcasts.all.find(f => f.feed === s.feed) || Object.assign({
                            follow: true,
                            book: book
                        }, s)));
                    page._finding = false;
                    page._problem = problem;
                });
                return;
            }
            if (page.tab !== "radio" || asked.trim().length < 2)
                return;
            page.radio.search(asked, list => {
                if (asked !== page.query)
                    return;
                page._found = list.filter(s => !Media.isFm(s));
                page._finding = false;
            });
        }
    }

    function open(row, index) {
        const item = row.item;
        switch (row.kind) {
        case "song":
            // In Favourites the songs around it are the starred ones.
            const songs = rows.filter(r => r.kind === "song").map(r => r.item);
            center.playTracks(songs, songs.indexOf(item));
            return;
        case "recording":
            center.playTracks(rows.map(r => r.item.track), index);
            return;
        case "station":
            if (Media.isFm(item))
                center.playFm(item);
            else
                center.playOnline(item, rows.filter(r => r.kind === "station" && !Media.isFm(r.item)).map(r => r.item));
            return;
        case "show":
            const go = item.book ? _playBook : _openShow;
            if (item.follow)
                center.podcasts.follow(item.feed, () => go(item));
            else
                go(item);
            return;
        case "add":
            pageStack.push(Qt.resolvedUrl("ui/FolderPicker.qml"), {
                service: center.podcasts.service,
                heading: qsTr("Add audiobooks"),
                about: qsTr("Choose a book's folder, or a folder of books. The files stay where they are, and copies are shown once."),
                none: qsTr("No sound files are in this folder."),
                icon: "music",
                changed: center.podcasts.reload
            });
            return;
        case "album":
            pageStack.push(Qt.resolvedUrl("../pages/SongsPage.qml"), {
                music: music,
                title: item.name,
                tracks: Library.albumTracks(music.tracks, item.name)
            });
            return;
        case "playlist":
            if (tab === "starred")
                center.playPlaylist(item);
            else
                pageStack.push(Qt.resolvedUrl("../pages/SongsPage.qml"), {
                    music: music,
                    title: item.name,
                    playlistId: item.id
                });
            return;
        }
    }

    // A book plays at once, with its controls; its chapters are a key away.
    function _playBook(show) {
        center.podcasts.playBook(show.feed, plays => {
            if (status !== PageStatus.Active)
                return;
            if (plays)
                openNow();
            else
                _openShow(show);
        });
    }

    function _openShow(show) {
        pageStack.push(Qt.resolvedUrl("ShowPage.qml"), {
            podcasts: center.podcasts,
            feed: show.feed,
            name: show.name,
            book: show.book === true
        });
    }

    function openSound() {
        center.sound.reload();
        pageStack.push(Qt.resolvedUrl("SoundPage.qml"), {
            sound: center.sound
        });
    }

    function openNow() {
        if (center.source === "song")
            pageStack.push(Qt.resolvedUrl("PlayingPage.qml"), {
                music: music,
                center: center
            });
        else if (stationsShown)
            pageStack.pop();
        else
            show(center.onAir ? "fm" : "radio");
    }

    // The row stays until the time to undo it is over.
    function deleteRow(row, delegate) {
        delegate.remorseDelete(() => {
            if (row.kind === "recording")
                radio.deleteRecording(row.item.info.file);
            else
                music.savePlaylists(Playlists.remove(music.playlists, row.item.id));
        });
    }

    readonly property var actions: {
        const fm = tab === "fm";
        const on = fm ? radio.onFm : center.playing;
        const idle = !fm && center.now.kind === "";
        const skips = !fm && center.now.kind === "podcast";
        const list = [
            {
                id: "previous",
                icon: "previous",
                name: skips ? center.podcasts.backName : qsTr("Previous"),
                off: idle
            },
            {
                id: "toggle",
                icon: on ? "pause" : "play",
                name: on ? qsTr("Pause") : qsTr("Play"),
                on: on,
                off: idle
            },
            {
                id: "next",
                icon: "next",
                name: skips ? center.podcasts.onwardName : qsTr("Next"),
                off: idle
            }
        ];
        const search = {
            id: "search",
            icon: "search",
            name: qsTr("Search")
        };
        const starred = {
            id: "starred",
            icon: "favourite",
            name: qsTr("Favourites")
        };
        switch (tab) {
        case "songs":
            return list.concat([
                {
                    id: "shuffle",
                    icon: "shuffle",
                    name: qsTr("Shuffle"),
                    off: music.tracks.length === 0
                },
                search]);
        case "lists":
            return list.concat([
                {
                    id: "new",
                    icon: "new",
                    name: qsTr("New list")
                },
                starred]);
        case "fm":
            return list.concat(stationsShown ? [
                {
                    id: "dial",
                    icon: "dial",
                    name: qsTr("Dial")
                },
                {
                    id: "scan",
                    icon: "scan",
                    name: radio.scanning ? qsTr("Scanning") : qsTr("Scan"),
                    on: radio.scanning,
                    off: radio.scanning || center.recording
                }
            ] : [
                {
                    id: "stations",
                    icon: "stations",
                    name: qsTr("Stations")
                },
                {
                    id: "record",
                    icon: center.recording ? "stop" : "record",
                    name: center.recording ? qsTr("Stop rec.") : qsTr("Record"),
                    alert: center.recording,
                    off: !radio.onFm
                }
            ]);
        case "radio":
            return list.concat([search, starred]);
        case "podcasts":
            return list.concat([search,
                {
                    id: "look",
                    icon: "scan",
                    name: center.podcasts.busy ? qsTr("Looking") : qsTr("Look again"),
                    on: center.podcasts.busy,
                    off: center.podcasts.shows.length === 0
                }
            ]);
        case "books":
            return list.concat([search,
                {
                    id: "shelf",
                    icon: "playlist",
                    name: shelfOrders.find(o => o.id === shelfOrder).name
                }
            ]);
        case "recordings":
            return list.concat([
                {
                    id: "fm",
                    icon: "dial",
                    name: qsTr("FM")
                },
                starred]);
        case "starred":
            return list.concat([
                {
                    id: "songs",
                    icon: "song",
                    name: qsTr("Songs")
                },
                {
                    id: "fm",
                    icon: "dial",
                    name: qsTr("FM"),
                    off: !radio.tuner
                }
            ]);
        }
        return list.concat([
            {
                id: "songs",
                icon: "song",
                name: qsTr("Songs")
            },
            starred]);
    }

    function act(id) {
        const fm = tab === "fm";
        switch (id) {
        case "previous":
            return fm ? center.stepFm(false) : center.step(false);
        case "toggle":
            return fm ? center.toggleFm() : center.toggle();
        case "next":
            return fm ? center.stepFm(true) : center.step(true);
        case "shuffle":
            return music.player.shuffleTracks(music.tracks);
        case "search":
            return search.forceActiveFocus();
        case "new":
            return pageStack.push(Qt.resolvedUrl("../pages/NewPlaylistDialog.qml"), {
                music: music
            });
        case "stations":
            return _showStations();
        case "dial":
            return pageStack.pop();
        case "scan":
            return scan();
        case "look":
            return center.podcasts.refresh(true);
        case "record":
            return center.toggleRecording();
        case "shelf":
            return openShelfMenu();
        }
        show(id);
    }

    function _showStations() {
        pageStack.push(Qt.resolvedUrl("MediaPage.qml"), {
            music: music,
            center: center,
            tab: "fm",
            stationsShown: true
        });
    }

    function scan() {
        if (center.recording)
            center.notice(qsTr("Stop recording first"));
        else if (center._aerial())
            radio.scan();
    }

    function _step(by) {
        const i = tabs.findIndex(t => t.id === tab);
        show(tabs[(i + by + tabs.length) % tabs.length].id);
    }

    // The keys of the approved design, for the page and for a focused row.
    function key(event) {
        const row = list.activeFocus && list.currentIndex >= 0 ? rows[list.currentIndex] : null;
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
        if (event.modifiers & Qt.ControlModifier)
            return false;
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Right:
            if (stationsShown)
                return false;
            _step(event.key === Qt.Key_Right ? 1 : -1);
            return true;
        case Qt.Key_Space:
            act("toggle");
            return true;
        case Qt.Key_Menu:
            if (tab === "books")
                openShelfMenu();
            else
                openSound();
            return true;
        }
        if (searchable) {
            // Typing searches, as everywhere on a BlackBerry.
            if (/^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
                search.forceActiveFocus();
                search.text += event.text;
                return true;
            }
            return false;
        }
        if (row && event.key === Qt.Key_F && ["station", "song", "playlist"].indexOf(row.kind) >= 0) {
            center.star(row.kind, row.item);
            return true;
        }
        if (row && event.key === Qt.Key_D && (tab === "recordings" || tab === "lists")) {
            deleteRow(row, list.currentItem);
            return true;
        }
        if (tab === "lists" && event.key === Qt.Key_N) {
            act("new");
            return true;
        }
        if (tab !== "fm")
            return false;
        const preset = Media.digit(event);
        if (preset > 0) {
            if (row && stationsShown)
                center.savePreset(preset, Media.khz(row.item));
            else
                center.tunePreset(preset);
            return true;
        }
        switch (event.key) {
        case Qt.Key_J:
        case Qt.Key_K:
            const up = event.key === Qt.Key_K;
            if (shift)
                center.tune(radio.frequency + (up ? 100 : -100));
            else
                center.stepFm(up);
            return true;
        case Qt.Key_F:
            if (dial.station)
                center.star("station", dial.station);
            return true;
        case Qt.Key_R:
            center.toggleRecording();
            return true;
        case Qt.Key_S:
            scan();
            return true;
        case Qt.Key_L:
            act(stationsShown ? "dial" : "stations");
            return true;
        }
        return false;
    }

    readonly property string hint: {
        switch (tab) {
        case "fm":
            return stationsShown ? qsTr("Enter tune · F star · 1-9 save preset · Space on/off") : center.recording ? qsTr("R stop recording · Space off") : qsTr("Space on/off · J/K station · Shift+J/K 0.1 · 1-9 presets · F star · R record");
        case "songs":
            return qsTr("Type to search · Enter play · Space pause");
        case "radio":
            return qsTr("Type to search · Enter play · Space pause");
        case "podcasts":
            return qsTr("Type to find a show · Enter open · Space pause");
        case "books":
            return qsTr("Type to find a book · Enter play · Space pause · Menu order, sleep");
        case "lists":
            return qsTr("Enter open · N new list · F star · D delete");
        case "starred":
            return qsTr("Enter play · F remove star");
        case "recordings":
            return qsTr("Enter play · D delete");
        }
        return "";
    }

    // Before the page's own keys and a focused row's: Space is the player's
    // here.
    Keys.forwardTo: [keys]
    Item {
        id: keys

        Keys.onPressed: event => {
            if (page.key(event))
                event.accepted = true;
        }
    }

    // The aerial has no signal of its own: ask while FM is on screen.
    Timer {
        interval: 3000
        repeat: true
        triggeredOnStart: true
        running: page.tab === "fm" && page.status === PageStatus.Active && Application.state === Qt.ApplicationActive
        onTriggered: page.radio.refresh()
    }
    Binding {
        target: page.center
        property: "bandShown"
        value: page.tab === "fm" && page.status === PageStatus.Active
    }

    Rectangle {
        anchors.fill: parent
        color: Look.black
    }

    Item {
        id: titleRow

        width: parent.width
        height: 34 * page.u

        Text {
            objectName: "pageTitle"
            x: 14 * page.u
            anchors.verticalCenter: parent.verticalCenter
            text: page.stationsShown ? qsTr("FM stations") : qsTr("Media")
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 20 * page.u
            font.weight: Font.Bold
        }
        MouseArea {
            id: soundButton

            objectName: "soundButton"
            anchors.right: parent.right
            width: 46 * page.u
            height: parent.height
            onClicked: page.openSound()
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("Sound")
            Accessible.onPressAction: clicked(null)

            SableIcon {
                anchors.centerIn: parent
                name: page.center.sound.kind
                size: 22 * page.u
                color: soundButton.pressed || page.center.sound.on ? Look.accent : Look.ink
            }
        }
        Row {
            anchors {
                right: soundButton.left
                rightMargin: 4 * page.u
                verticalCenter: parent.verticalCenter
            }
            spacing: 5 * page.u

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: page.tab === "fm" && page.radio.headset
                width: 7 * page.u
                height: width
                radius: width / 2
                color: Look.accent
            }
            Text {
                objectName: "headerNote"
                text: {
                    if (page.tab === "fm")
                        return page.radio.headset ? qsTr("Headphones") : qsTr("No headphones");
                    if (page.music.scanning)
                        return qsTr("Looking for music…");
                    if (page.tab === "songs" && page.music.tracks.length > 0)
                        return page.music.tracks.length === 1 ? qsTr("1 song") : qsTr("%1 songs").arg(page.music.tracks.length);
                    return "";
                }
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 13 * page.u
            }
        }
    }

    TabStrip {
        id: strip

        objectName: "tabs"
        anchors.top: titleRow.bottom
        width: parent.width
        u: page.u
        tabs: page.stationsShown ? [
            {
                id: "all",
                name: qsTr("All")
            },
            {
                id: "starred",
                name: qsTr("Favourites")
            },
            {
                id: "presets",
                name: qsTr("Presets")
            }
        ] : page.tabs
        current: page.stationsShown ? page.stationFilter : page.tab
        onPicked: id => {
            if (page.stationsShown)
                page.stationFilter = id;
            else
                page.show(id);
        }
    }

    // The search field, there once it is used.
    Rectangle {
        id: searchBox

        anchors.top: strip.bottom
        width: parent.width
        height: visible ? 38 * page.u : 0
        visible: page.searchable && (search.activeFocus || page.query !== "")
        color: Look.raised

        MediaIcon {
            id: glass

            x: 14 * page.u
            anchors.verticalCenter: parent.verticalCenter
            name: "search"
            size: 20 * page.u
            color: Look.muted
        }
    }
    TextInput {
        id: search

        objectName: "search"
        anchors {
            left: parent.left
            leftMargin: 42 * page.u
            right: parent.right
            rightMargin: 14 * page.u
            verticalCenter: searchBox.verticalCenter
        }
        opacity: searchBox.visible ? 1 : 0
        text: ""
        onTextEdited: page.query = text
        color: Look.ink
        selectionColor: Look.accent
        clip: true
        inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
        font.family: Theme.fontFamily
        font.pixelSize: 16 * page.u
        Accessible.role: Accessible.EditableText
        Accessible.name: prompt.text
        onTextChanged: page.query = text

        Connections {
            target: page
            function onQueryChanged() {
                if (search.text !== page.query)
                    search.text = page.query;
            }
        }
        Keys.onPressed: event => {
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (list.count > 0) {
                    list.currentIndex = 0;
                    list.forceActiveFocus();
                    list.currentItem.forceActiveFocus();
                }
                event.accepted = true;
            } else if (event.key === Qt.Key_Escape && text !== "") {
                text = "";
                page.forceActiveFocus();
                event.accepted = true;
            } else if (event.key === Qt.Key_Backspace && text === "") {
                page.forceActiveFocus();
                event.accepted = true;
            }
        }

        Text {
            id: prompt

            anchors.verticalCenter: parent.verticalCenter
            visible: search.text === ""
            text: page.tab === "radio" ? qsTr("Station, genre or place") : page.tab === "podcasts" ? qsTr("Show, person or subject") : page.tab === "books" ? qsTr("Title or author") : qsTr("Song, artist or album")
            color: Look.muted
            font: search.font
        }
    }

    Item {
        id: body

        anchors {
            top: searchBox.bottom
            bottom: hintBar.top
        }
        width: parent.width
        clip: true

        FmView {
            id: dial

            objectName: "fmView"
            anchors.fill: parent
            visible: page.dialShown
            u: page.u
            center: page.center
        }

        SilicaListView {
            id: list

            objectName: "mediaList"
            anchors.fill: parent
            visible: !page.dialShown
            model: page.rows
            currentIndex: -1

            delegate: MediaRow {
                id: row

                required property int index

                width: list.width
                u: page.u
                center: page.center
                Keys.forwardTo: [keys]
                onClicked: {
                    list.currentIndex = index;
                    page.open(modelData, index);
                }
                onStarToggled: page.center.star(kind, item)
                menu: kind === "album" ? null : rowMenu

                Component {
                    id: rowMenu

                    ContextMenu {
                        MenuItem {
                            visible: row.starrable
                            text: row.starred ? qsTr("Remove from favourites") : qsTr("Add to favourites")
                            onClicked: page.center.star(row.kind, row.item)
                        }
                        MenuItem {
                            readonly property int free: Media.freePreset(page.center.presets)

                            visible: row.fm && row.preset === 0 && free > 0
                            text: qsTr("Save as preset %1").arg(free)
                            onClicked: page.center.savePreset(free, Media.khz(row.item))
                        }
                        MenuItem {
                            visible: row.kind === "song"
                            text: qsTr("Add to a list")
                            onClicked: pageStack.push(Qt.resolvedUrl("../pages/AddToPlaylistPage.qml"), {
                                music: page.music,
                                track: row.item
                            })
                        }
                        MenuItem {
                            visible: row.kind === "song"
                            text: qsTr("Add to the play queue")
                            onClicked: page.music.player.enqueue(row.item)
                        }
                        MenuItem {
                            visible: row.kind === "recording" || (row.kind === "playlist" && page.tab === "lists")
                            text: qsTr("Delete")
                            onClicked: page.deleteRow(row.modelData, row)
                        }
                    }
                }
            }

            VerticalScrollDecorator {}
        }

        // Why a page is empty, and what fills it.
        Column {
            id: empty

            objectName: "empty"
            anchors.centerIn: parent
            width: parent.width - 56 * page.u
            spacing: 6 * page.u
            visible: list.visible && list.count === 0

            readonly property var words: {
                switch (page.tab) {
                case "songs":
                case "albums":
                    if (page.query.trim() !== "")
                        return [qsTr("Nothing found"), ""];
                    if (!page.music.loaded || page.music.scanning)
                        return [qsTr("Looking for music…"), ""];
                    return [qsTr("No music yet"), qsTr("Copy MP3, FLAC or other audio files into the Music folder. They show up here by themselves.")];
                case "books":
                    return [page.shelfOrder === "finished" ? qsTr("Nothing finished yet") : qsTr("Nothing begun"), ""];
                case "lists":
                    return [qsTr("No lists yet"), qsTr("Press N, or New list below.")];
                case "starred":
                    return [qsTr("No favourites yet"), qsTr("Press F on a song, a list or a station.")];
                case "fm":
                    if (page.stationFilter === "presets")
                        return [qsTr("No presets yet"), qsTr("Press 1 to 9 on a station to save it.")];
                    if (page.stationFilter === "starred")
                        return [qsTr("No favourite stations yet"), qsTr("Press F on a station.")];
                    return page.radio.scanning ? [qsTr("Looking for stations…"), qsTr("This takes about half a minute.")] : [qsTr("No stations yet"), qsTr("Press S, or Scan below, with headphones plugged in.")];
                case "podcasts":
                    if (page._finding)
                        return [qsTr("Searching…"), ""];
                    if (page.query.trim().length > 1)
                        return [qsTr("Nothing found"), page._problem !== "" ? page._problem : qsTr("Try a show's name, or put its feed's address here.")];
                    return page.center.podcasts.loaded ? [qsTr("No podcasts yet"), qsTr("Type a show's name to find it.")] : ["", ""];
                case "books":
                    if (page._finding)
                        return [qsTr("Searching…"), ""];
                    if (page.query.trim().length > 1)
                        return [qsTr("Nothing found"), page._problem !== "" ? page._problem : qsTr("Try the title's first word, or the author's last name.")];
                    return page.center.podcasts.loaded ? [qsTr("No audiobooks yet"), qsTr("Type a title or an author to find a free one at LibriVox, or put a book's files in a folder in Music/Audiobooks.")] : ["", ""];
                case "radio":
                    if (page._finding)
                        return [qsTr("Searching…"), ""];
                    return page.query.trim().length > 1 ? [qsTr("Nothing found"), qsTr("Try a station's name, a genre like jazz, or a city.")] : [qsTr("Radio over the internet"), qsTr("Type a station, a genre or a city.")];
                }
                return [qsTr("No recordings yet"), qsTr("Press R while an FM station plays.")];
            }

            Repeater {
                model: 2

                Text {
                    required property int index

                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: empty.words[index]
                    visible: text !== ""
                    color: index === 0 ? Look.ink : Look.muted
                    font.family: Theme.fontFamily
                    font.pixelSize: (index === 0 ? 19 : 14) * page.u
                }
            }
        }
    }

    Rectangle {
        id: hintBar

        anchors.bottom: now.top
        width: parent.width
        height: visible ? 18 * page.u : 0
        visible: page.hint !== ""
        color: Look.black

        Text {
            objectName: "hint"
            anchors.centerIn: parent
            width: parent.width - 16 * page.u
            horizontalAlignment: Text.AlignHCenter
            text: page.hint
            elide: Text.ElideRight
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 11 * page.u
        }
    }

    NowStrip {
        id: now

        anchors.bottom: bar.top
        width: parent.width
        // The dial says it all when it is what plays.
        visible: center.now.kind !== "" && !(page.dialShown && page.center.onAir)
        u: page.u
        center: page.center
        onClicked: page.openNow()
    }

    ControlBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: page.actions
        onPicked: id => page.act(id)
    }
    SideMenu {
        id: sideMenu

        objectName: "sideMenu"
        u: page.u
    }
}
