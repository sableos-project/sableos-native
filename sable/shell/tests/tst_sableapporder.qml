import QtQuick
import QtTest
import MarathonOS.Shell
import "../../../shell/qml/models" as Models

TestCase {
    name: "SableAppOrder"

    ListModel {
        id: apps

        function getAppAtIndex(index) {
            return get(index);
        }
    }

    Models.FilteredAppModel {
        id: model

        sourceModel: apps
        hiddenApps: []
        sortOrder: "alphabetical"
    }

    // None goes first for being Marathon's own.
    function test_theAppsGoFromAToZ() {
        for (const name of ["Phone", "Calendar", "Aurora Store", "Messages"])
            apps.append({
                "id": name.toLowerCase(),
                "name": name
            });
        model.rebuildFilteredList();
        compare(model.filteredApps.map(app => app.name), ["Aurora Store", "Calendar", "Messages", "Phone"]);
    }
}
