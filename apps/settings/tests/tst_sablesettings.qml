import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "../sable/Places.js" as Places
import "../sable/Access.js" as Access
import "../sable/ui/Look.js" as Look
import ".."

// SableOS's own pages of Settings (apps/settings/sable).
TestCase {
    id: testCase

    name: "SableSettings"
    when: windowShown
    visible: true
    width: 1440
    height: 2400

    Component {
        id: appComponent

        SettingsApp {
            width: 720
            height: 720
        }
    }

    function init() {
        Settings.reset();
        Apps.reset();
        Permissions.reset();
        Modem.reset();
        Navigation.reset();
        Security.reset();
        AndroidApps.reset();
        PortalPermissions.reset();
        Network.reset();
        Bluetooth.reset();
        Display.reset();
        Audio.reset();
        Power.reset();
        SettingsController.reset();
    }

    function twoSims() {
        Modem.sims = [
            {
                slot: 1,
                name: "Personal",
                operator: "Harbour",
                registered: true,
                service: "mobile",
                strength: 80,
                networkType: "LTE"
            },
            {
                slot: 2,
                operator: "Northline",
                registered: true,
                service: "mobile",
                strength: 60,
                networkType: "5G"
            }
        ];
        Modem.cards = [
            {
                slot: 1,
                carrier: "Harbour",
                number: "+12025550142",
                iccid: "8901",
                imei: "3501"
            },
            {
                slot: 2,
                carrier: "Northline"
            }
        ];
    }

    function ids(page) {
        return page.list.shown.map(r => r.id);
    }

    function start(size) {
        const app = createTemporaryObject(appComponent, testCase, size || {});
        tryVerify(() => app.pageStack.currentPage !== null);
        tryCompare(app.pageStack.currentPage, "status", PageStatus.Active);
        if (size)
            app.pageStack.currentPage.design.dpi = size.dpi;
        return app;
    }

    function open(name) {
        const app = start();
        verify(app.openPage(name, PageStackAction.Immediate));
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.status === PageStatus.Active);
        return app;
    }

    function topPage(app, name) {
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.objectName === name, 3000, name);
        return app.pageStack.currentPage;
    }

    function row(page, id) {
        const found = page.list.shown.find(r => r.id === id);
        verify(found, id);
        return found;
    }

    function press(page, id) {
        page.list.press(row(page, id), page.list.shown.findIndex(r => r.id === id));
    }

    function rowsOf(app) {
        return findChild(app.pageStack.currentPage, "rows");
    }

    // Nothing Marathon lists is lost, and all of it has an icon there is.
    function test_everythingHasAPlace() {
        const ids = Places.everything().map(Places.idOf);
        const placed = [].concat(...Places.grouped(Places.everything()).map(g => g.entries.map(Places.idOf)));
        compare(placed.concat(Places.inside).sort(), ids.slice().sort());
        for (const id of ids)
            verify(Look.glyphs[Places.icons[id]], id);
        for (const p of Logic.permissionNames)
            verify(Look.glyphs[Access.icon(p)], p);
        compare(Places.grouped([
            {
                page: "newthing",
                title: "New"
            }
        ])[0].entries.length, 1);
    }

    function test_mainList() {
        const app = start();
        const list = rowsOf(app);
        compare(list.shown[0].id, "wifi");
        compare(list.shown[0].section, "Used most");
        verify(!list.shown.some(r => r.id === "permissions"));
        compare(list.shown.find(r => r.id === "security").title, "Security and privacy");
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        keyClick(Qt.Key_Down);
        compare(list.currentIndex, 1);
    }

    function test_openAndBack() {
        const app = start();
        rowsOf(app).shown.find(r => r.id === "security").act();
        const page = topPage(app, "sableSecurityPage");
        tryVerify(() => page.list.currentItem && page.list.currentItem.activeFocus);
        keyClick(Qt.Key_Return);
        topPage(app, "lockPage");
        app.handleBack();
        topPage(app, "sableSecurityPage");
        app.handleBack();
        topPage(app, "mainPage");
    }

    // Typing searches, in everyday words, and Enter opens the first.
    function test_search() {
        const app = start();
        const list = rowsOf(app);
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        for (const k of ["g", "p", "s"])
            keyClick(k);
        tryCompare(list, "count", 1);
        compare(list.shown[0].id, "permissions");
        keyClick(Qt.Key_Return);
        topPage(app, "accessPage");
    }

    // What is called so comes first.
    function test_searchOrder() {
        const found = Places.search("priv").map(Places.idOf);
        compare(found.slice(0, 2).sort(), ["privacyswitch", "security"]);
        verify(found.indexOf("permissions") > 1);
        compare(Places.search(""), []);
    }

    function test_searchNothing() {
        const app = start();
        const list = rowsOf(app);
        tryVerify(() => list.currentItem && list.currentItem.activeFocus);
        for (const k of ["q", "z", "x"])
            keyClick(k);
        tryCompare(list, "count", 0);
        tryVerify(() => findChild(app, "noResults").visible);
        keyClick(Qt.Key_Escape);
        tryVerify(() => list.count > 10);
    }

    // Every link other apps use still lands.
    function test_links_data() {
        return [
            {
                tag: "security",
                name: "sableSecurityPage"
            },
            {
                tag: "permissions",
                name: "accessPage"
            },
            {
                tag: "permissions/camera",
                name: "accessAppsPage"
            },
            {
                tag: "android",
                name: "androidPage"
            }
        ];
    }

    function test_links(data) {
        const app = start();
        verify(app.openLink(data.tag, {}, PageStackAction.Immediate));
        topPage(app, data.name);
    }

    function test_lock() {
        const app = open("security");
        press(app.pageStack.currentPage, "lock");
        const page = topPage(app, "lockPage");
        compare(row(page, "pin").value, "Add");
        press(page, "delay");
        tryCompare(page.list, "opened", "delay");
        const choice = row(page, "delay-3");
        compare(choice.name, "1 minute");
        press(page, "delay-3");
        compare(Settings.autoLockTimeout, 60);
        compare(row(page, "delay").value, "1 minute");
        compare(page.list.opened, "");
        // Back closes the choices, not the page.
        press(page, "delay");
        app.handleBack();
        compare(page.list.opened, "");
        compare(app.pageStack.currentPage, page);
        const was = Settings.showNotificationsOnLockScreen;
        press(page, "notifications");
        compare(Settings.showNotificationsOnLockScreen, !was);
    }

    function test_simHours() {
        twoSims();
        Modem.cards = [1, 2].map(slot => ({
                    slot: slot,
                    iccid: "890" + slot
                }));
        Modem.dataSim = 1;
        const app = start();
        app.pageStack.push(Qt.resolvedUrl("../sable/SimPage.qml"), {
            slot: 2
        }, PageStackAction.Immediate);
        const sim = topPage(app, "simPage");
        press(sim, "hours");
        const page = topPage(app, "simHoursPage");
        compare(page.list.shown.length, 2);
        press(page, "on");
        const now = () => Modem.sims.find(s => s.slot === 2);
        compare([now().days, now().from, now().to], [62, 480, 1080]);
        compare(row(page, "days").value, "Weekdays");
        press(page, "days");
        // Saturday too, then not.
        press(page, "days-5");
        compare(now().days, 126);
        press(page, "days-5");
        compare(now().days, 62);
        verify(row(sim, "hours").detail.startsWith("Weekdays, "));
        press(page, "on");
        compare(now().days, 0);
    }

    function test_face() {
        const app = open("security");
        press(app.pageStack.currentPage, "lock");
        const lock = topPage(app, "lockPage");
        verify(!lock.list.shown.some(r => r.id === "face"));
        Security.hasFaceCamera = true;
        verify(row(lock, "face").busy);
        Security.hasQuickPIN = true;
        press(lock, "face");
        const page = topPage(app, "facePage");
        press(page, "learn");
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage !== page);
        app.pageStack.currentPage.pin = "1234";
        app.pageStack.currentPage.accept();
        const learning = topPage(app, "faceLearnPage");
        compare(Security.calls, [["enrollFace", "1234"]]);
        const headline = findChild(learning, "faceHeadline");
        Security.faceStatus("fetch", 40, 100);
        compare(headline.text, "Downloading");
        verify(findChild(learning, "faceWords").text.includes("40%"));
        Security.faceStatus("look", 0, 0);
        compare(learning.filled, 0);
        // What the camera sees, two pixels of it.
        verify(!learning.seen);
        Security.facePicture = "data:image/x-portable-pixmap;base64," + Qt.btoa("P6\n2 1\n255\nabcdef");
        tryVerify(() => learning.seen);
        compare(findChild(learning, "faceMirror").implicitWidth, 2);
        Security.faceStatus("aside", 0, 0);
        verify(headline.text.includes("one side"));
        Security.faceStatus("step", 7, 7);
        compare(learning.filled, 1);
        Security.faceEnrolled = true;
        Security.faceLearnt();
        compare(headline.text, "Done");
        app.pageStack.pop(undefined, PageStackAction.Immediate);
        // Left when it was done: nothing to stop.
        compare(Security.calls.length, 1);
        compare(row(topPage(app, "facePage"), "learn").title, "Look again");
        compare(page.more[0].name, "Remove my face");
    }

    function test_faceStopsWhenLeft() {
        const app = open("security");
        app.pageStack.push(Qt.resolvedUrl("../sable/FaceLearnPage.qml"), {
            pin: "1234"
        }, PageStackAction.Immediate);
        topPage(app, "faceLearnPage");
        app.pageStack.pop(undefined, PageStackAction.Immediate);
        tryVerify(() => Security.calls.some(c => c[0] === "cancelFace"));
    }

    // A wrong password brings the dialog back with the PIN in it.
    function test_pin() {
        const app = open("security");
        press(app.pageStack.currentPage, "lock");
        const page = topPage(app, "lockPage");
        page.setPin("123456", "wrong");
        compare(Security.calls, [["set", "123456", "wrong"]]);
        verify(row(page, "pin").busy);
        Security.authenticationFailed("No");
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage !== page);
        compare(app.pageStack.currentPage.pin, "123456");
        compare(app.pageStack.currentPage.error, "No");
        compare(page.pending, "");
    }

    function test_accessByType() {
        const app = open("permissions/location");
        const page = topPage(app, "accessAppsPage");
        compare(row(page, "weather").on, false);
        press(page, "weather");
        compare(Permissions.calls, [["weather", "location", true, true]]);
        compare(row(page, "weather").on, true);
        compare(page.list.shown[0].id, "weather");
    }

    // The microphone's switch does not stop SableOS's apps yet, and says so.
    function test_accessSaysWhatItDoesNotDo() {
        Apps.append({
            id: "notes2",
            name: "Notes",
            icon: "",
            version: "1",
            isProtected: false
        });
        AndroidApps.permissionApps = {
            microphone: [
                {
                    pkg: "org.x",
                    label: "X",
                    granted: true,
                    fixed: false
                }
            ]
        };
        const page = topPage(open("permissions/microphone"), "accessAppsPage");
        compare(page.list.shown[0].id, "shownOnly");
        press(page, "deckard.org.x");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setPermission", "org.x", "microphone", false]);
        const none = topPage(open("permissions/sms"), "accessAppsPage");
        compare(none.list.count, 0);
    }

    function test_accessByApp() {
        const app = open("permissions");
        const page = topPage(app, "accessPage");
        tryVerify(() => page.list.currentItem && page.list.currentItem.activeFocus);
        keyClick(Qt.Key_Right);
        compare(page.view, "app");
        press(page, "weather");
        const weather = topPage(app, "appAccessPage");
        compare(weather.title, "Weather");
        compare(weather.list.shown.map(r => r.id), ["network", "location"]);
        compare(row(weather, "network").on, true);
        press(weather, "network");
        compare(Permissions.calls[0], ["weather", "network", false, true]);
        app.pageStack.pop(undefined, PageStackAction.Immediate);
        press(page, "deckard.org.fdroid.fdroid");
        const droid = topPage(app, "appAccessPage");
        compare(droid.list.shown.map(r => r.id), ["bluetooth", "camera"]);
        verify(row(droid, "camera").busy);
        press(droid, "camera");
        verify(!AndroidApps.calls.some(c => c[0] === "setPermission"));
        press(droid, "bluetooth");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setPermission", "org.fdroid.fdroid", "bluetooth", false]);
    }

    function test_limits() {
        Security.dataEncryption = "pin";
        Security.remoteConnection = "on";
        const app = open("security");
        press(app.pageStack.currentPage, "limits");
        const page = topPage(app, "limitsPage");
        verify(row(page, "storage").detail.indexOf("6-digit PIN") > 0);
        verify(row(page, "remote").alert);
    }

    // What cannot be taken back is asked first; Cancel and Back do nothing.
    function test_android() {
        const app = open("android");
        const page = topPage(app, "androidPage");
        verify(row(page, "state").detail.indexOf("734") >= 0);
        press(page, "keep");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setStartAtLogin", false]);
        page.showMore();
        verify(page.menu.open);
        app.handleBack();
        verify(!page.menu.open);
        compare(app.pageStack.currentPage, page);
        const reset = page.more.find(i => i && i.name === "Reset Android");
        reset.act();
        verify(page.sheet.open);
        app.handleBack();
        verify(!page.sheet.open);
        reset.act();
        keyClick(Qt.Key_Return);
        verify(!AndroidApps.calls.some(c => c[0] === "resetAndroid"));
        reset.act();
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Return);
        verify(AndroidApps.calls.some(c => c[0] === "resetAndroid"));
        press(page, "google");
        const google = topPage(app, "googlePage");
        press(google, "push");
        compare(AndroidApps.calls[AndroidApps.calls.length - 1], ["setGoogleServices", "push", false]);
    }

    function test_mobileOneSim() {
        const page = topPage(open("cellular"), "mobilePage");
        compare(ids(page), ["sim1", "dataOn", "roaming"]);
        compare(row(page, "sim1").on, undefined);
        press(page, "dataOn");
        verify(Modem.dataEnabled);
        press(page, "roaming");
        verify(Modem.dataRoamingAllowed);
        Modem.simPresent = false;
        compare(ids(page), []);
        compare(page.emptyTitle, "No SIM card");
        tryCompare(page.list, "count", 0);
    }

    function test_mobileTwoSims() {
        twoSims();
        const app = open("cellular");
        const page = topPage(app, "mobilePage");
        compare(ids(page), ["sim1", "sim2", "calls", "texts", "data"]);
        compare(row(page, "sim1").title, "Personal");
        compare(row(page, "sim1").detail, "Harbour, +1 202 555 0142, LTE");
        compare(row(page, "sim2").title, "Northline");
        compare(row(page, "data").value, "Off");
        press(page, "data");
        press(page, "data-0");
        verify(Modem.dataEnabled);
        verify(row(page, "sim1").detail.endsWith("LTE, Mobile data"));
        // Mobile data keeps its SIM on.
        press(page, "sim1");
        verify(!Modem.sims[0].off);
        press(page, "sim2");
        verify(Modem.sims[1].off);
        compare(row(page, "sim2").detail, "Off");
        // With one SIM there is nothing to choose, nor to move data to.
        compare(row(page, "calls").value, "Personal");
        compare(row(page, "calls").choices.length, 1);
        compare(row(page, "data").choices.length, 2);
        verify(!ids(page).includes("failover"));
        press(page, "sim2");
        press(page, "calls");
        press(page, "calls-2");
        compare(Modem.callsSim, 0);
        compare(row(page, "calls").value, "Ask every time");
        press(page, "data");
        press(page, "data-1");
        compare(Modem.dataSim, 2);
        press(page, "failover");
        verify(row(page, "failover").on);
        // Enter opens the SIM; Space turns it.
        wait(50);
        page.list.focusRow(0);
        tryVerify(() => page.list.currentItem && page.list.currentItem.activeFocus);
        keyClick(Qt.Key_Space);
        verify(Modem.sims[0].off);
        keyClick(Qt.Key_Return);
        const sim = topPage(app, "simPage");
        compare(sim.title, "Personal");
        verify(!row(sim, "use").on);
        // Off, it has nothing to set.
        compare(ids(sim), ["name", "use", "hours", "number", "iccid", "imei"]);
        press(sim, "use");
        verify(row(sim, "elsewhere"));
        // Data and roaming are each SIM's own; data goes by one of them.
        verify(!row(sim, "dataOn").on);
        press(sim, "dataRoaming");
        verify(Modem.sims[0].dataRoaming && !Modem.sims[1].dataRoaming);
        press(sim, "dataOn");
        compare(Modem.dataSim, 1);
        verify(row(sim, "dataOn").on && row(sim, "use").busy);
        press(sim, "dataOn");
        verify(!Modem.dataEnabled);
        // Without data the SIM may go off, and the other is the one for data.
        press(sim, "use");
        verify(Modem.sims[0].off);
        compare(Modem.dataSim, 2);
        press(sim, "use");
        verify(!ids(sim).includes("apn"));
        press(sim, "mode");
        press(sim, "mode-1");
        compare(Modem.sims[0].allowed, 6);
        verify(!row(sim, "home").on);
        press(sim, "home");
        verify(Modem.sims[0].homeOnly);
        verify(row(sim, "home").on);
        verify(!ids(sim).includes("dataRoaming")); // it never roams
        verify(!ids(sim).includes("wifiCalling")); // not on every phone
        Modem.sims = Modem.sims.map(s => Object.assign({}, s, {
                hasWays: true
            }));
        press(sim, "wifiCalling");
        verify(Modem.sims[0].wifiCalling && row(sim, "wifiCalling").on);
        press(sim, "otherCalling");
        verify(Modem.sims[0].otherCalling && row(sim, "otherCalling").on);
        verify(!ids(sim).includes("way"));
        Modem.sims = Modem.sims.map(s => Object.assign({}, s, {
                way: "sim",
                wayState: "failed"
            }));
        compare(row(sim, "way").value, "Couldn't connect. Trying again.");
        press(sim, "tone");
        const tones = topPage(app, "tonesPage");
        press(tones, "/sounds/ring_bright.wav");
        compare(Modem.sims[0].ringtone, "/sounds/ring_bright.wav");
        press(tones, "phone");
        compare(Modem.sims[0].ringtone, "");
        app.pageStack.pop(undefined, PageStackAction.Immediate);
        press(topPage(app, "simPage"), "textTone");
        const texts = topPage(app, "tonesPage");
        compare(row(texts, "phone").title, "The phone's sound");
        texts.choose("/sounds/note.wav");
        compare(Modem.sims[0].textTone, "/sounds/note.wav");
        compare(Modem.sims[0].ringtone, "");
    }

    function test_simsInAirplaneMode() {
        twoSims();
        Modem.sims = Modem.sims.map(s => Object.assign({}, s, {
                registered: false,
                service: "none",
                hasWays: true
            }));
        const page = topPage(open("cellular"), "mobilePage");
        verify(row(page, "sim2").detail.endsWith("No service"));
        Network.airplaneModeEnabled = true;
        verify(row(page, "airplane").detail.includes("Wi-Fi calling"));
        verify(row(page, "sim2").detail.endsWith("Airplane mode"));
        Modem.sims = Modem.sims.map(s => Object.assign({}, s, {
                service: "wifi"
            }));
        verify(row(page, "sim2").detail.endsWith("Wi-Fi calling"));
    }

    function test_noDataWhereItMayNotRoam() {
        twoSims();
        Modem.sims = Modem.sims.map(s => Object.assign({}, s, {
                roaming: true
            }));
        const page = topPage(open("cellular"), "mobilePage");
        press(page, "data");
        press(page, "data-1");
        verify(!Modem.dataEnabled);
        Modem.setSimRoaming(2, true);
        press(page, "data");
        press(page, "data-1");
        verify(Modem.dataEnabled);
        compare(Modem.dataSim, 2);
    }

    function test_wifi() {
        Network.wifiConnected = true;
        Network.wifiSsid = "Home";
        Network.availableNetworks = [
            {
                ssid: "Home",
                strength: 90,
                known: true,
                secured: true
            },
            {
                ssid: "Cafe",
                strength: 20
            }
        ];
        const app = open("wifi");
        const page = topPage(app, "wifiPage");
        compare(ids(page), ["wifi", "current", "network-Cafe"]);
        page.list.focusRow(2);
        tryVerify(() => page.list.currentItem.activeFocus);
        // One that comes goes under those there are; one that goes leaves the focus on its row.
        Network.availableNetworks = [
            {
                ssid: "Attic",
                strength: 50,
                known: true
            },
            {
                ssid: "Cafe",
                strength: 30
            }
        ];
        compare(ids(page), ["wifi", "current", "network-Cafe", "network-Attic"]);
        page.list.focusRow(3);
        Network.availableNetworks = [
            {
                ssid: "Attic",
                strength: 50,
                known: true
            }
        ];
        compare(ids(page), ["wifi", "current", "network-Attic"]);
        tryCompare(page.list, "currentIndex", 2);
        tryVerify(() => page.list.currentItem.activeFocus);
        // More has what can be done with the row in focus.
        page.showMore();
        compare(page.menu.items.map(i => i.name), ["Details", "Forget network", "Search again", "Add network", "Saved networks"]);
        page.menu.pick(1);
        verify(page.sheet.open);
        page.sheet.answer(true);
        verify(Network.calls.some(c => c[0] === "forget" && c[1] === "Attic"));
        press(page, "wifi");
        verify(!row(page, "wifi").on);
        compare(row(page, "wifi").detail, "Turning off…");
        tryCompare(Network, "wifiEnabled", false);
        compare(ids(page), ["wifi"]);
        compare(page.pending, undefined);
    }

    function test_wifiPassword() {
        Network.availableNetworks = [
            {
                ssid: "Cafe",
                strength: 20,
                secured: true,
                security: "WPA2"
            }
        ];
        const app = open("wifi");
        const page = topPage(app, "wifiPage");
        press(page, "network-Cafe");
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage !== page);
        compare(SettingsController.wifiDialogSsid, "Cafe");
    }

    function test_savedNetworks() {
        Network.saved = [
            {
                ssid: "Old"
            }
        ];
        const app = open("wifi");
        app.pageStack.currentPage.more.find(m => m && m.key === "S").act();
        const page = topPage(app, "savedNetworksPage");
        compare(ids(page), ["saved-Old"]);
        page.forget("Old");
        page.sheet.answer(true);
        compare(ids(page), []);
        compare(Network.calls[Network.calls.length - 1], ["forget", "Old"]);
    }

    function test_bluetooth() {
        const app = open("bluetooth");
        const page = topPage(app, "bluetoothPage");
        compare(ids(page), ["bluetooth"]);
        press(page, "bluetooth");
        tryVerify(() => Bluetooth.enabled && Bluetooth.scanning);
        Bluetooth.pairedDevices = [
            {
                address: "AA",
                name: "Buds",
                icon: "headset",
                connected: false
            }
        ];
        Bluetooth.devices = [
            {
                address: "BB",
                name: "Speaker",
                rssi: -50
            },
            {
                address: "11:22:33:44:55:66",
                name: "",
                rssi: -40
            }
        ];
        compare(ids(page), ["bluetooth", "paired-AA", "device-BB", "unnamed"]);
        press(page, "unnamed");
        compare(ids(page).length, 5);
        press(page, "paired-AA");
        compare(row(page, "paired-AA").detail, "Connecting…");
        Bluetooth.pairedDevices = [Object.assign({}, Bluetooth.pairedDevices[0], {
                connected: true
            })];
        compare(row(page, "paired-AA").detail, "Connected");
        row(page, "paired-AA").menu.filter(m => m).pop().act();
        page.sheet.answer(true);
        compare(Bluetooth.calls[Bluetooth.calls.length - 1], ["unpair", "AA"]);
        press(page, "device-BB");
        tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage !== page);
        compare(SettingsController.bluetoothDialogAddress, "BB");
        verify(!Bluetooth.scanning);
    }

    // Left and Right move a level, and so does a finger.
    function test_displayLevels() {
        const page = topPage(open("display"), "displayPage");
        tryVerify(() => page.list.currentItem && page.list.currentItem.activeFocus);
        keyClick(Qt.Key_Right);
        fuzzyCompare(Display.brightness, 0.55, 0.001);
        keyClick(Qt.Key_Left);
        keyClick(Qt.Key_Left);
        fuzzyCompare(Display.brightness, 0.45, 0.001);
        const line = findChild(page.list.currentItem, "line");
        mousePress(line, line.width / 2, line.height / 2);
        mouseMove(line, line.width, line.height / 2);
        mouseRelease(line, line.width, line.height / 2);
        fuzzyCompare(Display.brightness, 1, 0.001);
        press(page, "brightness");
        verify(row(page, "warmth").busy);
        press(page, "nightLight");
        verify(!row(page, "warmth").busy);
        const was = Display.nightLightTemperature;
        row(page, "warmth").set(row(page, "warmth").level + row(page, "warmth").step);
        verify(Display.nightLightTemperature < was);
    }

    function test_display() {
        const app = start();
        verify(app.openPage("screentimeout", PageStackAction.Immediate));
        const page = topPage(app, "displayPage");
        tryVerify(() => page.list.current.id === "timeout" && page.list.currentItem.activeFocus);
        press(page, "timeout");
        press(page, "timeout-4");
        compare(Settings.screenTimeout, 0);
        compare(row(page, "timeout").value, "Never");
        press(page, "scale");
        press(page, "scale-4");
        compare(Settings.userScaleFactor, 1.25);
        press(page, "rotation");
        verify(Display.rotationLocked);
        verify(!ids(page).includes("shadeFrom"));
        press(page, "nightshade");
        press(page, "shade-weather");
        compare(Settings.nightshadeItems, ["clock", "battery", "notifications"]);
        verify(!ids(page).includes("nightFrom"));
        press(page, "schedule");
        press(page, "schedule-2");
        verify(ids(page).includes("nightFrom"));
        // The rows of a phone with a second screen, and of one on e-paper.
        verify(!ids(page).includes("back"));
        verify(!ids(page).includes("resting"));
    }

    function test_backScreen() {
        Settings.values = {
            "backScreen/there": "true"
        };
        const display = open("display");
        press(topPage(display, "displayPage"), "back");
        verify(topPage(display, "backScreenPage"));
        verify(rowsOf(start()).shown.some(r => r.id === "backscreen"));
        const app = open("backscreen");
        const page = topPage(app, "backScreenPage");
        press(page, "backFace");
        press(page, "backFace-1");
        compare(Settings.values["backScreen/face"], "stacked");
        press(page, "backWeather");
        compare(Settings.values["backScreen/weather"], "false");
        press(page, "backTouch");
        compare(Settings.values["backScreen/touch"], "false");
        press(page, "backCharging");
        compare(Settings.values["backScreen/charging"], "true");
        verify(row(page, "backCharging").on);
        press(page, "backSeconds");
        press(page, "backSeconds-2");
        compare(Settings.values["backScreen/seconds"], "30");
        row(page, "backBrightness").set(70);
        compare(Settings.values["backScreen/brightness"], "70");
        press(page, "backMusic");
        compare(Settings.values["backScreen/music"], "false");
        press(page, "backApps");
        const apps = topPage(app, "backScreenAppsPage");
        const first = ids(apps)[0];
        press(apps, first);
        compare(Settings.values["backScreen/without"], first);
        verify(!row(apps, first).on);
        press(apps, first);
        compare(Settings.values["backScreen/without"], "");
        app.pageStack.pop(page, PageStackAction.Immediate);
        press(page, "backOn");
        verify(!ids(page).includes("backSeconds"));
        Settings.values = {};
    }

    function test_paper() {
        Display.refreshControls = true;
        const page = topPage(open("display"), "displayPage");
        press(page, "resting");
        press(page, "resting-1");
        compare(Display.restingRefreshMode, "text");
        press(page, "refresh");
        compare(Display.fullRefreshes, 1);
        verify(!ids(page).includes("motion"));
    }

    function test_sound() {
        Audio.streams.append({
            streamId: 7,
            appName: "Music",
            volume: 0.5,
            muted: false
        });
        const app = open("sound");
        const page = topPage(app, "soundPage");
        press(page, "profile");
        press(page, "profile-2");
        compare(Settings.audioProfile, "vibrate");
        row(page, "media").set(65);
        fuzzyCompare(Audio.volume, 0.65, 0.001);
        press(page, "mute");
        verify(Audio.muted);
        compare(row(page, "media").value, "Muted");
        row(page, "alarmVolume").set(30);
        fuzzyCompare(Settings.alarmVolume, 0.3, 0.001);
        row(page, "stream-7").set(20);
        compare(row(page, "stream-7").value, "20%");
        row(page, "stream-7").menu[0].act();
        compare(row(page, "stream-7").value, "Muted");
        press(page, "alarm");
        const tones = topPage(app, "tonesPage");
        compare(tones.list.current.id, "/sounds/alarm_dawn.wav");
        press(tones, "/sounds/alarm_bell.wav");
        compare(Settings.alarmSound, "/sounds/alarm_bell.wav");
        compare(Audio.previewed, ["/sounds/alarm_bell.wav"]);
    }

    function test_battery() {
        const page = topPage(open("battery"), "batteryPage");
        compare(row(page, "level").title, "80% left");
        press(page, "profile");
        press(page, "profile-2");
        verify(Power.isPowerSaveMode);
        compare(row(page, "profile").value, "Power saver");
        press(page, "profile");
        press(page, "profile-0");
        verify(!Power.isPowerSaveMode);
        compare(Power.powerProfile, "performance");
        press(page, "period");
        press(page, "period-1");
        compare(page.hours, 168);
        verify(ids(page).includes("voltage"));
        // Every row is reached, the graph too.
        wait(50);
        tryVerify(() => page.list.activeFocus);
        page.list.focusRow(ids(page).indexOf("graph"));
        keyClick(Qt.Key_Down);
        compare(page.list.current.id, "voltage");
    }

    function phones() {
        return [
            {
                tag: "q25",
                width: 720,
                height: 720,
                dpi: 280
            },
            {
                tag: "titan2",
                width: 1440,
                height: 1440,
                dpi: 420
            },
            {
                tag: "pixel7",
                width: 1080,
                height: 2400,
                dpi: 420
            }
        ];
    }

    function test_everyPhone_data() {
        return phones();
    }

    // The same rows at the size of each phone, at least a finger high.
    function test_everyPhone(data) {
        Security.hasQuickPIN = true;
        Security.dataEncryption = "pin";
        twoSims();
        for (const name of ["", "security", "permissions", "android", "cellular", "wifi", "bluetooth", "display", "backscreen", "sound", "battery"]) {
            const app = start({
                width: data.width,
                height: data.height,
                dpi: data.dpi
            });
            if (name !== "")
                verify(app.openPage(name, PageStackAction.Immediate));
            tryVerify(() => !app.pageStack.busy && app.pageStack.currentPage.status === PageStatus.Active);
            const page = app.pageStack.currentPage;
            page.design.dpi = data.dpi;
            const list = rowsOf(app);
            tryVerify(() => list.currentItem !== null && list.height > 0);
            verify(list.currentItem.height >= 46 * page.u - 1, name);
            verify(findChild(page, "bar").height + list.height < data.height);
        }
    }
}
