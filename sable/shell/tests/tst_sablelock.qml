pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/components"

TestCase {
    id: tc

    name: "SableLock"
    when: windowShown

    // A folder for pictures; none unless asked for.
    property string shots

    Window {
        id: win

        width: 720
        height: 720
        visible: true
        color: "black"

        MarathonLockScreen {
            id: lock
        }
    }

    SignalSpy {
        id: tapped
        target: lock
        signalName: "notificationTapped"
    }
    SignalSpy {
        id: camera
        target: lock
        signalName: "cameraLaunched"
    }
    SignalSpy {
        id: unlock
        target: lock
        signalName: "unlockRequested"
    }

    function add(id, appId, title, body, minutesAgo, icon) {
        NotificationService.append({
            "id": id,
            "appId": appId,
            "title": title,
            "body": body,
            "icon": icon || "",
            "timestamp": Date.now() - minutesAgo * 60000,
            "isRead": false
        });
    }

    function init() {
        AppModel.names = {
            "messages": "Messages",
            "email": "Mail",
            "phone": "Phone"
        };
        NotificationService.clear();
        lock.openStack("");
        SettingsManagerCpp.set("calendar/events", []);
        add(1, "messages", "Jamie Lee", "Thanks, see you tomorrow.", 60);
        add(2, "messages", "Alex Rivera", "Dinner at 6? I can book a table.", 5);
        add(3, "email", "Morgan Chen", "Project update", 20);
        add(4, "phone", "Missed call", "Priya Nair", 90, "phone-x");
        for (const spy of [tapped, camera, unlock])
            spy.clear();
        waitForRendering(lock);
    }

    function shot(name) {
        if (shots === "")
            return;
        wait(150);
        grabImage(win.contentItem).save(shots + "/" + name + ".png");
    }

    function counts() {
        return Array.from(findChild(lock, "sableLockCounts").children).filter(c => c.visible && c.appId !== undefined);
    }

    function test_theCountsReplaceMarathonsCards() {
        compare(counts().map(c => c.appId + c.stackSize), ["messages2", "email1", "phone1"]);
        verify(!findChild(lock, "lockNotifications").visible);
        verify(!findChild(lock, "unlockHint").visible);
        verify(!findChild(lock, "sableLockNext").visible);
        const clock = findChild(lock, "sableLockClock");
        compare(clock.horizontalAlignment, Text.AlignLeft);
        verify(findChild(lock, "sableLockHint").visible);
        const row = findChild(lock, "sableLockCounts");
        verify(row.mapToItem(lock, 0, row.height).y < findChild(lock, "sableLockCamera").mapToItem(lock, 0, 0).y + 1, "nothing overlaps");
        shot("lock");
    }

    // As the approved screen has it: the time left, the battery right.
    function test_theStatusBarHasTheTimeFirst() {
        const clock = findChild(lock, "statusClock");
        const battery = findChild(lock, "statusBattery");
        const radios = findChild(lock, "statusRadios");
        SessionStore.isOnLockScreen = true;
        verify(clock.x < 60);
        verify(clock.x + clock.width < radios.x);
        verify(radios.x + radios.width <= battery.x);
        verify(battery.x + battery.width > win.width - 60);
    }

    function test_sendersWithoutAnAppShareOneBell() {
        add(5, "org.example.Sync", "Sync", "Finished", 3);
        add(6, "Marathon", "Welcome", "Swipe in from the left edge", 200);
        tryVerify(() => counts().length === 4);
        const bell = counts().find(c => c.plain);
        waitForRendering(lock);
        shot("lock-bell");
        mouseClick(bell);
        compare(lock.expandedApp, bell.appId);
        shot("lock-bell-open");
    }

    function test_todaysNextEventShows() {
        const now = new Date();
        const pad = n => String(n).padStart(2, "0");
        SettingsManagerCpp.set("calendar/events", [
            {
                "title": "Planning call",
                "date": now.getFullYear() + "-" + pad(now.getMonth() + 1) + "-" + pad(now.getDate()),
                "time": "23:58",
                "endTime": "23:59"
            }
        ]);
        SystemStatusStore.timeString = "tick";
        const next = findChild(lock, "sableLockNext");
        tryVerify(() => next.visible);
        shot("lock-next");
        verify(next.mapToItem(lock, 0, next.height).y < findChild(lock, "sableLockCounts").mapToItem(lock, 0, 0).y, "nothing overlaps");
    }

    function test_aCountOpensToItsMessages() {
        mouseClick(counts()[0]);
        compare(lock.expandedApp, "messages");
        verify(findChild(lock, "sableLockPeek").visible);
        const list = findChild(lock, "sableLockMessages");
        const shown = () => Array.from(list.contentItem.children).filter(c => c.shown);
        tryVerify(() => shown().length === 2);
        shot("lock-open");
        const newest = shown().find(m => m.title === "Alex Rivera");
        mouseClick(newest);
        compare(tapped.signalArguments[0][0], 2);
        mouseClick(findChild(lock, "sableLockUnlock"));
        compare(unlock.count, 1);
        mouseClick(findChild(lock, "sableLockCollapse"));
        compare(lock.expandedApp, "");
        verify(!findChild(lock, "sableLockPeek").visible);
    }

    function test_theButtons() {
        mouseClick(findChild(lock, "sableLockCamera"));
        compare(camera.count, 1);
        verify(findChild(lock, "sableLockTorch").visible);
    }

    // Between the buttons a swipe up still unlocks.
    function test_aSwipeUpUnlocks() {
        mousePress(lock, 500, 500);
        for (let y = 480; y >= 200; y -= 20)
            mouseMove(lock, 500, y, 16);
        mouseRelease(lock, 500, 200);
        tryCompare(unlock, "count", 1);
        lock.swipeProgress = 0;
    }

    function test_hiddenWhereTheOwnerSaidSo() {
        SettingsManagerCpp.showNotificationsOnLockScreen = false;
        compare(counts().length, 0);
        SettingsManagerCpp.showNotificationsOnLockScreen = true;
    }
}
