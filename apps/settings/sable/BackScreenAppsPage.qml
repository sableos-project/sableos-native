import QtQuick
import Marathon.Platform 1.0

// The apps whose notifications the screen on the back shows. Kept are those
// switched off, so that a new app starts on.
RowsPage {
    id: page

    property var without: String(Settings.get("backScreen/without", "")).split(",").filter(id => id)

    function setShown(id, shown) {
        without = without.filter(w => w !== id).concat(shown ? [] : [id]);
        Settings.set("backScreen/without", without.join(","));
    }

    objectName: "backScreenAppsPage"
    title: qsTr("Apps on the back screen")
    rows: (Apps.getAllAppIds() || []).map(id => Apps.getApp(id)).filter(a => a && a.id).sort((a, b) => (a.name || a.id).localeCompare(b.name || b.id)).map(a => ({
                id: a.id,
                icon: a.id.startsWith("deckard.") ? "android" : "apps",
                title: a.name || a.id,
                on: without.indexOf(a.id) < 0,
                act: on => page.setShown(a.id, on)
            }))
}
