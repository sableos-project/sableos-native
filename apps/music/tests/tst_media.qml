import QtQuick
import QtTest
import QtMultimedia
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import ".."
import "../sable/Media.js" as Media

// Sable Media at the Zinwa Q25's app size: songs, FM and online radio.
TestCase {
    id: suite

    name: "Media"
    when: windowShown
    visible: true
    width: 720
    height: 604

    // A folder for pictures of the pages; none unless asked for.
    property string shots

    Component {
        id: libraryStub
        LibraryStub {
            Component.onCompleted: tracks = tracks.concat([
                {
                    id: 9,
                    path: "file:///home/user/Music/Recordings/2026-12-21 08.10.00 FM 106.1 Hits.opus",
                    title: "r1",
                    artist: "Hits",
                    album: "FM recordings",
                    duration: 750,
                    trackNumber: 0
                },
                {
                    id: 10,
                    path: "file:///home/user/Music/Recordings/2026-12-23 15.52.08 FM 106.9 Classic.opus",
                    title: "r2",
                    artist: "Classic",
                    album: "FM recordings",
                    duration: 42,
                    trackNumber: 0
                }
            ])
        }
    }
    Component {
        id: mediaStub
        MediaStub {}
    }
    Component {
        id: radioStub
        RadioStub {}
    }
    Component {
        id: playerComponent
        Player {}
    }
    Component {
        id: storeStub
        QtObject {
            property var value: ""
        }
    }
    Component {
        id: appComponent
        MusicApp {
            width: 720
            height: 604
        }
    }

    property var app
    property var page
    property var radio

    function init() {
        radio = createTemporaryObject(radioStub, suite);
        app = createTemporaryObject(appComponent, suite, {
            library: createTemporaryObject(libraryStub, suite),
            radio: radio,
            playlistStore: createTemporaryObject(storeStub, suite, {
                value: JSON.stringify([
                    {
                        id: 1,
                        name: "Road trip",
                        paths: ["file:///m/1.mp3", "file:///m/3.mp3"]
                    }
                ])
            }),
            sessionStore: createTemporaryObject(storeStub, suite),
            player: createTemporaryObject(playerComponent, suite, {
                media: createTemporaryObject(mediaStub, suite)
            })
        });
        app.center.presetStore = createTemporaryObject(storeStub, suite, {
            value: "{}"
        });
        app.center.starStore = createTemporaryObject(storeStub, suite, {
            value: "[]"
        });
        tryVerify(() => app.pageStack.currentPage !== null && app.pageStack.currentPage.status === PageStatus.Active);
        tryVerify(() => app.loaded);
        page = app.pageStack.currentPage;
        page.forceActiveFocus();
    }

    function item(name) {
        const found = findChild(app.pageStack.currentPage, name);
        verify(found, name);
        return found;
    }

    function shot(name) {
        if (shots === "")
            return;
        wait(400);
        grabImage(app).save(shots + "/media-" + name + ".png");
    }

    function test_songsAndRecordingsAreApart() {
        compare(app.tracks.length, 3);
        compare(app.recordings.length, 2);
        compare(app.recordings[0].info.station, "Classic");
        compare(page.rows.length, 3);
        page.show("recordings");
        compare(page.rows.length, 2);
        shot("recordings");
    }

    function test_tabsFollowTheTrackpadAndTheFinger() {
        compare(page.tab, "songs");
        keyClick(Qt.Key_Right);
        compare(page.tab, "albums");
        keyClick(Qt.Key_Left);
        keyClick(Qt.Key_Left);
        compare(page.tab, "recordings");
        mouseClick(item("tab-fm"));
        compare(page.tab, "fm");
        verify(item("fmView").visible);
    }

    function test_noTunerNoFm() {
        radio.tuner = false;
        verify(!page.tabs.some(t => t.id === "fm" || t.id === "recordings"));
        verify(page.tabs.some(t => t.id === "radio"));
    }

    function test_keysTuneAndRecord() {
        page.show("fm");
        keyClick(Qt.Key_Space);
        compare(radio.calls.pop(), "fm fm:106900");
        compare(item("bigFrequency").text, "106.9");
        compare(item("stationName").text, "Classic");
        radio.title = "Something Happened on the Way to Heaven";
        radio.artist = "Phil Collins";
        shot("fm");
        keyClick(Qt.Key_K);
        compare(radio.station.id, "fm:107700");
        keyClick(Qt.Key_K);
        compare(radio.station.id, "fm:104500");
        keyClick(Qt.Key_J, Qt.ShiftModifier);
        compare(radio.frequency, 104400);
        compare(item("stationName").text, "FM station");
        keyClick(Qt.Key_K);
        keyClick(Qt.Key_R);
        verify(app.center.recording);
        verify(item("fmStatus").text.startsWith("Recording 0:0"));
        shot("recording");
        keyClick(Qt.Key_R);
        verify(!app.center.recording);
        keyClick(Qt.Key_Space);
        verify(!radio.playing);
        compare(app.center.now.kind, "fm");
    }

    function test_theDialTunesWhereItIsLeft() {
        page.show("fm");
        const dial = item("dial");
        mouseClick(dial, dial.width / 2 - 8 * dial.step, 20);
        compare(radio.frequency, 106100);
        tryCompare(dial, "shown", 106100);
        mouseDrag(dial, dial.width / 2, 20, -10 * dial.step, 0);
        compare(radio.frequency, 107100);
    }

    function test_fmNeedsHeadphonesAndNeverGoesOnline() {
        radio.headset = false;
        page.show("fm");
        shot("no-headphones");
        keyClick(Qt.Key_Space);
        keyClick(Qt.Key_K);
        compare(radio.calls.length, 0);
        verify(!radio.playing);
        compare(item("fmStatus").text, "Headphones needed");
    }

    function test_stationsStarAndPreset() {
        page.show("fm");
        mouseClick(item("action-stations"));
        tryVerify(() => app.pageStack.currentPage !== page && app.pageStack.currentPage.status === PageStatus.Active);
        const stations = app.pageStack.currentPage;
        compare(stations.rows.length, 5);
        compare(stations.rows[0].item.name, "KY New York");
        const list = item("mediaList");
        tryVerify(() => list._trackpadList);
        keyClick(Qt.Key_Down);
        tryCompare(list, "currentIndex", 0);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
        keyClick(Qt.Key_F);
        verify(app.center.isStarred("station", radio.band[1]));
        keyClick(Qt.Key_3);
        compare(app.center.presets[3], 105300);
        shot("stations");
        keyClick(Qt.Key_Return);
        compare(radio.station.id, "fm:105300");
        stations.stationFilter = "starred";
        compare(stations.rows.length, 1);
        stations.stationFilter = "presets";
        compare(stations.rows.length, 1);
        keyClick(Qt.Key_L);
        tryCompare(app.pageStack, "currentPage", page);
        keyClick(Qt.Key_J);
        compare(radio.station.id, "fm:104500");
        keyClick(Qt.Key_3);
        compare(radio.station.id, "fm:105300");
    }

    function test_onlineStaysOnline() {
        page.show("radio");
        verify(page.rows.every(r => !Media.isFm(r.item)));
        shot("online");
        keyClick(Qt.Key_J);
        keyClick(Qt.Key_A);
        compare(item("search").text, "ja");
        tryVerify(() => radio.calls.indexOf("search ja") >= 0);
        tryCompare(page.rows, "length", 1);
        keyClick(Qt.Key_Return);
        keyClick(Qt.Key_Return);
        compare(radio.calls.pop(), "online c");
        compare(app.center.now.kind, "online");
        shot("online-search");
        verify(item("nowStrip").visible);
    }

    function test_onePlaysAtATime() {
        app.center.playTracks(app.tracks, 0);
        compare(app.center.now.kind, "song");
        app.center.playFm(radio.band[3]);
        compare(app.center.now.kind, "fm");
        verify(!app.player.playing);
        app.center.playTracks(app.tracks, 1);
        verify(!radio.playing);
        compare(app.center.now.title, "Cold");
    }

    function test_favouritesMixSongsListsAndStations() {
        app.center.star("song", app.tracks[0]);
        app.center.star("playlist", app.playlists[0]);
        app.center.star("station", radio.band[3]);
        app.center.star("station", radio.directory[0]);
        page.show("starred");
        compare(page.rows.map(r => r.kind).join(), "song,playlist,station,station");
        app.center.playFm(radio.band[3]);
        shot("favourites");
        app.center.star("song", app.tracks[0]);
        compare(page.rows.length, 3);
    }

    function test_typingFindsSongs() {
        shot("songs");
        keyClick(Qt.Key_W);
        compare(page.rows.length, 1);
        compare(page.rows[0].item.title, "Dawn");
        shot("search");
        keyClick(Qt.Key_Escape);
        compare(page.rows.length, 3);
        page.show("lists");
        shot("lists");
        page.show("albums");
        shot("albums");
    }

    // sabled for the tests: `calls` is what it was asked.
    Component {
        id: serviceStub
        QtObject {
            property var calls: []
            property var answers: ({})

            function ask(method, types, values, done, failed) {
                calls = calls.concat([[method].concat(values || []).map(v => JSON.stringify(v)).join(" ")]);
                const answer = answers[method];
                if (done)
                    done(answer instanceof Function ? answer(...values) : answer);
            }
        }
    }

    function episode(n, more) {
        return Object.assign({
            feed: "https://pod.example/f",
            show: "Harbour Tales",
            art: "",
            saving: -1,
            id: "e" + n,
            title: ["The lighthouse keeper", "Storm warning", "What the tide brought in"][n],
            date: 1796630400 - n * 604800,
            length: 3120 - n * 400,
            url: "https://pod.example/" + n + ".mp3",
            notes: "Ann walks the harbour wall with the last keeper of the light.\nMusic by the Pier Band.",
            file: "",
            place: 0,
            heard: false
        }, more);
    }

    function podcasts() {
        const service = createTemporaryObject(serviceStub, suite);
        service.answers = {
            Shows: JSON.stringify([
                {
                    feed: "https://pod.example/f",
                    name: "Harbour Tales",
                    author: "Ann Example",
                    art: "",
                    fault: "",
                    new: 2,
                    latest: 1796630400
                },
                {
                    feed: "https://pod.example/g",
                    name: "Small Machines",
                    author: "Workshop Radio",
                    art: "",
                    fault: "",
                    new: 0,
                    latest: 1796000000
                }
            ]),
            Episodes: JSON.stringify([episode(0), episode(1, {
                    place: 700,
                    file: "/home/user/Music/Podcasts/Harbour Tales/Storm warning.mp3"
                }), episode(2, {
                    heard: true
                })]),
            Search: JSON.stringify([
                {
                    feed: "https://pod.example/n",
                    name: "Night Harbour",
                    author: "Someone",
                    art: ""
                }
            ]),
            Refresh: false
        };
        app.center.podcasts.service = service;
        app.center.podcasts.speedStore = createTemporaryObject(storeStub, suite, {
            value: "1"
        });
        app.center.podcasts.bookSpeeds = createTemporaryObject(storeStub, suite, {
            value: "{}"
        });
        app.center.podcasts.skipStore = createTemporaryObject(storeStub, suite, {
            value: "15,30"
        });
        return service;
    }

    function current(name) {
        tryVerify(() => app.pageStack.currentPage.objectName === name && app.pageStack.currentPage.status === PageStatus.Active);
        return app.pageStack.currentPage;
    }

    function test_podcasts() {
        const service = podcasts();
        page.show("podcasts");
        compare(page.rows.map(r => r.item.name).join(), "New episodes,Harbour Tales,Small Machines");
        shot("podcasts");
        page.open(page.rows[1], 1);
        const show = current("showPage");
        const list = findChild(show, "episodes");
        compare(list.count, 3);
        verify(!app.mediaPageActive || !findChild(app, "nowPlayingPanel").open);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_D);
        verify(service.calls.indexOf('"Save" "https://pod.example/f" "e0"') >= 0);
        app.center.podcasts.busy = false;
        keyClick(Qt.Key_Down);
        shot("episodes");
        keyClick(Qt.Key_Return);
        compare(app.center.now.kind, "podcast");
        compare(app.center.now.title, "Storm warning");
        compare(String(app.player.media.source), "file:///home/user/Music/Podcasts/Harbour Tales/Storm warning.mp3");
        app.player.media.mediaStatus = MediaPlayer.LoadedMedia;
        compare(app.player.position, 700000);
        // On by half a minute, and its place is kept once it pauses.
        keyClick(Qt.Key_Right);
        compare(app.player.position, 730000);
        keyClick(Qt.Key_S);
        tryVerify(() => Math.abs(app.player.media.playbackRate - 1.1) < 0.01);
        keyClick(Qt.Key_Space);
        verify(service.calls.some(c => c === '"Keep" "https://pod.example/f" "e1" 730 2720 false'));
        keyClick(Qt.Key_M);
        verify(show.menu.open);
        shot("episode-menu");
        keyClick(Qt.Key_M);
        // How far a step goes is the owner's choice.
        app.center.podcasts.skipStore.value = "10,60";
        const at = app.player.position;
        keyClick(Qt.Key_Right);
        compare(app.player.position, at + 60000);
        keyClick(Qt.Key_Left);
        compare(app.player.position, at + 50000);
        compare(app.center.podcasts.onwardName, "On 60");
        keyClick(Qt.Key_T);
        verify(show.menu.open);
        shot("sleep-timer");
        keyClick(Qt.Key_Escape);
        keyClick(Qt.Key_I);
        current("notesPage");
        shot("notes");
        // A song plays at its own speed.
        app.center.podcasts.speedStore.value = "1.5";
        app.center.playTracks(app.tracks, 0);
        compare(app.player.media.playbackRate, 1);
    }

    function test_audiobooks() {
        const service = podcasts();
        const feed = "folder:/home/user/Music/Audiobooks/Whale";
        const chapter = (n, more) => Object.assign(episode(n), {
                feed: feed,
                show: "Whale",
                title: "Chapter " + (n + 1),
                url: "",
                file: "/home/user/Music/Audiobooks/Whale/" + n + ".mp3",
                date: 0
            }, more);
        service.answers = Object.assign({}, service.answers, {
            Shows: JSON.stringify([
                {
                    feed: feed,
                    name: "Whale",
                    author: "",
                    art: "",
                    fault: "",
                    book: true,
                    new: 2,
                    all: 3,
                    latest: 0
                }
            ]),
            Episodes: JSON.stringify([chapter(0, {
                    heard: true
                }), chapter(1, {
                    place: 60
                }), chapter(2)]),
            SearchBooks: JSON.stringify([
                {
                    feed: "https://librivox.org/rss/1",
                    name: "Whales of the North",
                    author: "Someone",
                    art: ""
                }
            ])
        });
        app.openRoute("/books");
        compare(page.tab, "books");
        compare(page.rows.map(r => r.kind), ["show", "add"]);
        compare(app.center.podcasts.shows.length, 0);
        shot("audiobooks");
        // It plays where it was left, with its controls on the screen.
        page.open(page.rows[0], 0);
        const playing = current("playingPage");
        compare(app.center.now.title, "Chapter 2");
        verify(app.player.playing);
        shot("audiobook-playing");
        keyClick(Qt.Key_Space);
        verify(!app.player.playing);
        app.pageStack.pop();
        current("mediaPage");
        page.open(page.rows[0], 0);
        current("playingPage");
        verify(app.player.playing);
        app.player.toggle();
        keyClick(Qt.Key_C);
        const show = current("showPage");
        compare(findChild(show, "episodes").currentIndex, 1);
        shot("chapters");
        // Its files are the owner's own.
        keyClick(Qt.Key_D);
        verify(!service.calls.some(c => c.startsWith('"DropFile"')));
        keyClick(Qt.Key_Return);
        compare(app.center.now.title, "Chapter 2");
        // Its speed is its own; podcasts keep theirs.
        const player = app.center.podcasts;
        player.stepSpeed(feed, 1);
        compare(player.speedOf(feed), 1.1);
        compare(player.speedOf("https://pod.example/f"), 1);
        tryVerify(() => Math.abs(app.player.media.playbackRate - 1.1) < 0.01);
        for (let i = 0; i < 20; i++)
            player.stepSpeed(feed, 1);
        compare(player.speed, 3);
        app.player.shuffle = true;
        app.player.repeatMode = "one";
        app.player.media.mediaStatus = MediaPlayer.EndOfMedia;
        compare(app.center.now.title, "Chapter 3");
        app.player.media.mediaStatus = MediaPlayer.LoadedMedia;
        app.player.media.mediaStatus = MediaPlayer.EndOfMedia;
        compare(app.center.now.title, "Chapter 3");
        verify(!app.player.playing);
        // It stops at the chapter's end, or after some minutes.
        player.chapter(-1);
        player.sleepAtEnd = true;
        app.player.media.mediaStatus = MediaPlayer.LoadedMedia;
        app.player.media.mediaStatus = MediaPlayer.EndOfMedia;
        compare(app.center.now.title, "Chapter 2");
        verify(!player.sleepAtEnd);
        player.chapter(1);
        verify(app.player.playing);
        player.sleep(10);
        compare(player.sleepLeft, 10);
        player.sleepAt = Date.now();
        tryVerify(() => !app.player.playing);
        compare(player.sleepAt, 0);
        app.pageStack.pop(page);
        current("mediaPage");
        for (const c of "whale")
            keyClick(c);
        tryVerify(() => page.rows.length === 2);
        compare(page.rows.map(r => !!r.item.follow), [false, true]);
    }

    function test_audiobooksInOrder() {
        const book = (name, author, used, part) => ({
                    name: name,
                    author: author,
                    used: used,
                    part: part,
                    new: part === 1 ? 0 : 2,
                    all: 2
                });
        const books = [book("B", "Z", 5, 0.2), book("D", "", 0, 0), book("A", "Y", 9, 1), book("C", "X", 7, 0.5)];
        const names = order => Media.shelf(books, order).map(b => b.name).join("");
        compare(names("heard"), "CBDA");
        compare(names("begun"), "CB");
        compare(names("title"), "ABCD");
        compare(names("author"), "CABD");
        compare(names("finished"), "A");
        podcasts();
        app.openRoute("/books");
        keyClick(Qt.Key_Menu);
        const menu = findChild(page, "sideMenu");
        verify(menu.open);
        shot("audiobooks-menu");
        for (let i = 0; i < 4; i++)
            keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(page.shelfOrder, "finished");
        compare(page.rows.length, 0);
    }

    function test_audiobooksFromAnotherFolder() {
        const service = podcasts();
        const row = (name, more) => Object.assign({
                name: name,
                path: "/home/user/" + name,
                folder: true,
                chosen: false,
                listed: false
            }, more);
        service.answers = Object.assign({}, service.answers, {
            Look: JSON.stringify({
                name: "",
                chosen: false,
                listed: false,
                whole: false,
                rows: [row("user")],
                added: []
            })
        });
        app.openRoute("/books");
        tryVerify(() => page.rows.length > 0 && page.rows[page.rows.length - 1].kind === "add");
        page.open(page.rows[page.rows.length - 1], 0);
        const top = current("folderPicker");
        compare(top.rows[0].name, "Phone");
        service.answers = Object.assign({}, service.answers, {
            Look: JSON.stringify({
                name: "Tapes",
                chosen: false,
                listed: false,
                whole: true,
                rows: [row("Whale"), row("1.mp3", {
                        folder: false
                    })],
                added: []
            })
        });
        keyClick(Qt.Key_Return);
        tryVerify(() => app.pageStack.currentPage !== top && app.pageStack.currentPage.status === PageStatus.Active);
        shot("audiobook-folder");
        keyClick(Qt.Key_A);
        verify(service.calls.indexOf('"Add" "/home/user/user"') >= 0);
    }

    function test_findingAPodcast() {
        const service = podcasts();
        page.show("podcasts");
        keyClick(Qt.Key_N);
        keyClick(Qt.Key_I);
        tryVerify(() => page.rows.length === 1 && page.rows[0].item.follow === true);
        shot("podcast-search");
        page.open(page.rows[0], 0);
        verify(service.calls.indexOf('"Follow" "https://pod.example/n"') >= 0);
        current("showPage");
    }

    function test_soundAndEqualizer() {
        const service = createTemporaryObject(serviceStub, suite);
        service.answers = {
            Outputs: JSON.stringify([
                {
                    id: "a",
                    name: "Built-in audio",
                    kind: "headphones",
                    used: true
                },
                {
                    id: "b",
                    name: "Bose QC Headphones",
                    kind: "bluetooth",
                    used: false
                }
            ]),
            Equalizer: JSON.stringify({
                on: false,
                preset: "",
                gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
            })
        };
        const sound = app.center.sound;
        sound.service = service;
        keyClick(Qt.Key_Menu);
        const front = current("soundPage");
        shot("sound");
        compare(sound.kind, "headphones");
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Down);
        tryVerify(() => front.rows()[1].activeFocus);
        keyClick(Qt.Key_Return);
        verify(service.calls.indexOf('"UseOutput" "b"') >= 0);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        current("equalizerPage");
        keyClick(Qt.Key_N);
        compare(sound.preset, "bass");
        verify(sound.on);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Up);
        compare(sound.gains[1], 6);
        compare(sound.preset, "");
        shot("equalizer");
        tryVerify(() => service.calls.some(c => c === '"SetEqualizer" true "" [6,6,4,2,0,0,0,0,0,0]'));
        keyClick(Qt.Key_P);
        shot("presets");
        keyClick(Qt.Key_Escape);
        keyClick(Qt.Key_Space);
        verify(!sound.on);
    }

    function test_nowPlaying() {
        app.center.playTracks(app.tracks, 0);
        page.openNow();
        const now = current("playingPage");
        compare(findChild(now, "playingTitle").text, app.tracks[0].title);
        shot("playing");
        keyClick(Qt.Key_N);
        compare(app.player.index, 1);
        keyClick(Qt.Key_Space);
        verify(!app.player.playing);
        keyClick(Qt.Key_R);
        compare(app.player.repeatMode, "all");
    }

    function test_data() {
        compare(Media.duration(5530), "1:32:10");
        compare(Media.duration(228), "3:48");
        compare(Media.clamp(87000), 87500);
        compare(Media.presetOf(Media.withPreset({
            1: 90000,
            2: 91000
        }, 1, 91000), 91000), 1);
        verify(Media.recording({
            path: "file:///m/Recordings/song.mp3"
        }) === null);
    }
}
