import QtQuick
import QtTest
import Sailfish.Silica 1.0 as Silica
import MarathonOS.Shell
import "../../shell/qml/components"

TestCase {
    id: tc

    name: "TaskCard"
    when: windowShown
    width: 540
    height: 1140

    ListModel {
        id: tasks
    }

    GridView {
        id: grid

        anchors.fill: parent
        cellWidth: width / 2
        cellHeight: height / 2
        reuseItems: true
        model: tasks
        delegate: TaskCard {
            width: GridView.view.cellWidth
            height: GridView.view.cellHeight
            coverSize: Qt.size(width, height * 0.8)
        }
    }

    function cardRoot(card) {
        for (const child of card.children)
            if (child.closing !== undefined)
                return child;
        return null;
    }

    function init() {
        failOnWarning(/onAppRegistered|Cannot assign.*undefined/);
        AppInstances.unregister("feeder");
        AppInstances.unregister("settings");
        tasks.clear();
        for (const name of ["Feeder", "Settings"])
            tasks.append({
                taskId: name,
                appId: name.toLowerCase(),
                title: name,
                icon: "",
                type: "marathon",
                surfaceId: -1
            });
        tryCompare(grid, "count", 2);
        // ListModel count changes synchronously, but the reusable delegates
        // may still represent the previous model before the next layout.
        grid.forceLayout();
    }

    function cleanup() {
        AppInstances.unregister("feeder");
        AppInstances.unregister("settings");
    }

    function previewFor(index, appId) {
        tryVerify(() => {
            const card = grid.itemAtIndex(index);
            if (!card || card.appId !== appId)
                return false;
            const preview = findChild(card, "liveAppPreview");
            return !!preview && preview.trackedAppId === appId;
        }, 5000, "waiting for live preview of " + appId);
        return findChild(grid.itemAtIndex(index), "liveAppPreview");
    }

    function test_livePreviewTracksRegistration() {
        const feederPreview = previewFor(0, "feeder");
        const settingsPreview = previewFor(1, "settings");
        const feederLive = createTemporaryQmlObject('import QtQuick; Item { width: 540; height: 960 }', tc);
        const settingsLive = createTemporaryQmlObject('import QtQuick; Item { width: 540; height: 960 }', tc);
        verify(feederLive);
        verify(settingsLive);
        verify(feederLive !== settingsLive);
        compare(feederPreview.liveApp, null);
        compare(settingsPreview.liveApp, null);

        AppInstances.register("settings", settingsLive);
        tryCompare(settingsPreview, "liveApp", settingsLive);
        compare(feederPreview.trackedAppId, "feeder");
        compare(feederPreview.liveApp, null);

        AppInstances.register("feeder", feederLive);
        tryCompare(feederPreview, "liveApp", feederLive);
        compare(settingsPreview.liveApp, settingsLive);
        AppInstances.unregister("feeder");
        tryCompare(feederPreview, "liveApp", null);
        compare(settingsPreview.liveApp, settingsLive);
        AppInstances.unregister("settings");
        tryCompare(settingsPreview, "liveApp", null);
    }

    // Its close takes the task, and the card goes with it: the card's
    // restore after a second must not bring a removed card's face back over
    // the one that took its place.
    function test_aRemovedCardStaysClosed() {
        tryVerify(() => grid.itemAtIndex(0) !== null);
        const card = grid.itemAtIndex(0);
        const root = cardRoot(card);
        verify(root);
        root.closing = true;
        card.closeTask();
        tasks.remove(0);
        tryCompare(grid, "count", 1);
        wait(1300);
        verify(root.closing);
        compare(root.opacity, 0);
    }

    // The title sits on the wallpaper under the card.
    function test_theBannerTitleTakesTheBackdropsTone() {
        tryVerify(() => grid.itemAtIndex(1) !== null);
        const card = grid.itemAtIndex(1);
        const tone = findChild(card, "bannerTone");
        const title = findChild(card, "bannerTitle");
        tone.light = true;
        tryCompare(title, "color", Silica.Theme.darkPrimaryColor);
        tone.light = false;
        tryCompare(title, "color", Silica.Theme.lightPrimaryColor);
    }
}
