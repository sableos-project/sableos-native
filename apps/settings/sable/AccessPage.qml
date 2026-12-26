import QtQuick
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic
import "ui"
import "Access.js" as Access

// What apps may use: by the kind of access, or by app. Tab and the left and
// right arrows change between the two.
RowsPage {
    id: page

    property string view: "type"
    // From the "permissions/<name>" route: that one opens over the list.
    property string focusAppId

    function show(name) {
        pageStack.push(Qt.resolvedUrl("AccessAppsPage.qml"), {
            permission: name
        });
    }

    function pick(view) {
        page.view = view;
        list.focusRow(0);
    }

    function types() {
        return Logic.permissionNames.map(n => Object.assign({
                name: n
            }, Permissions.describe(n))).filter(d => !d.restricted).map(d => ({
                    id: d.name,
                    icon: Access.icon(d.name),
                    title: d.label,
                    detail: d.description,
                    act: () => page.show(d.name)
                }));
    }

    function apps() {
        const own = (Apps.getAllAppIds() || []).map(id => Apps.getApp(id)).filter(a => a && a.id && !a.id.startsWith("deckard.") && (a.permissions || []).length > 0).map(a => ({
                    id: a.id,
                    name: a.name || a.id,
                    detail: a.isProtected ? qsTr("Part of the system") : qsTr("SableOS app")
                }));
        const android = AndroidApps.apps.map(a => ({
                    id: a.id,
                    name: a.name,
                    detail: qsTr("Android app")
                }));
        return own.concat(android).sort((a, b) => a.name.localeCompare(b.name)).map(a => ({
                    id: a.id,
                    icon: a.id.startsWith("deckard.") ? "android" : "apps",
                    title: a.name,
                    detail: a.detail,
                    act: () => pageStack.push(Qt.resolvedUrl("AppAccessPage.qml"), {
                            appId: a.id,
                            name: a.name
                        })
                }));
    }

    objectName: "accessPage"
    title: qsTr("App access")
    rows: view === "type" ? types() : apps()
    pressed: event => {
        const other = event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab || event.key === (page.view === "type" ? Qt.Key_Right : Qt.Key_Left);
        if (other)
            page.pick(page.view === "type" ? "app" : "type");
        return other;
    }
    over: TabRow {
        objectName: "tabs"
        width: page.width
        u: page.u
        names: [
            {
                id: "type",
                name: qsTr("By type")
            },
            {
                id: "app",
                name: qsTr("By app")
            }
        ]
        current: page.view
        onPicked: id => page.pick(id)
    }
    more: [AndroidApps.available ? {
            icon: "key",
            name: qsTr("Special access for Android"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/AndroidAccessListPage.qml"))
        } : null]

    Component.onCompleted: if (AndroidApps.available)
        AndroidApps.refresh()

    Connections {
        target: page

        function onStatusChanged() {
            if (page.status !== PageStatus.Active || page.focusAppId === "")
                return;
            const name = page.focusAppId;
            page.focusAppId = "";
            if (Logic.permissionNames.indexOf(name) >= 0)
                Qt.callLater(page.show, name);
        }
    }
}
