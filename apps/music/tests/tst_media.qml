import QtQuick
import QtTest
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
