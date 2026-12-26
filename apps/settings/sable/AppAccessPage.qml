import QtQuick
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "Access.js" as Access

// All that one app may use.
RowsPage {
    id: page

    property string appId
    property string name
    readonly property string pkg: appId.startsWith("deckard.") ? appId.substring(8) : ""
    property var android: ({})
    property int revision: 0

    function row(permission, on, fixed, act) {
        const about = Permissions.describe(permission);
        return {
            id: permission,
            icon: Access.icon(permission),
            title: about.label,
            detail: about.description,
            on: on,
            busy: fixed,
            act: act
        };
    }

    function own() {
        const app = Apps.getApp(appId) || {};
        return (app.permissions || []).filter(p => app.isProtected || !Permissions.describe(p).restricted).map(p => row(p, !!app.isProtected || Permissions.hasPermission(appId, p), !!app.isProtected, on => {
                Permissions.setPermission(appId, p, on, true);
                revision++;
            }));
    }

    objectName: "appAccessPage"
    title: name
    note: pkg === "" && (Apps.getApp(appId) || {}).isProtected ? qsTr("Part of the system") : ""
    emptyTitle: qsTr("Asks for nothing")
    rows: {
        revision;
        return pkg === "" ? own() : (android.permissions || []).map(p => row(p.name, !!p.granted, !!p.fixed, on => AndroidApps.setPermission(pkg, p.name, on)));
    }
    more: [
        {
            icon: "info",
            name: qsTr("About this app"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/AppInfoPage.qml"), {
                    appId: page.appId
                })
        }
    ]

    Component.onCompleted: if (pkg !== "")
        AndroidApps.loadApp(pkg)

    Connections {
        target: page.pkg !== "" ? AndroidApps : null

        function onAppLoaded(pkg, app) {
            if (pkg === page.pkg)
                page.android = app;
        }
        function onAppChanged(pkg) {
            if (pkg === page.pkg)
                AndroidApps.loadApp(pkg);
        }
        function onFailed(pkg, action, error) {
            if (pkg !== page.pkg || action !== "setPermission")
                return;
            Notices.show(qsTr("Couldn't change that: %1").arg(error));
            AndroidApps.loadApp(pkg);
        }
    }
    Connections {
        target: Permissions

        function onPermissionGranted(appId, permission) {
            page.revision++;
        }
        function onPermissionDenied(appId, permission) {
            page.revision++;
        }
    }
}
