import QtQuick
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "Access.js" as Access

// The apps that ask for one kind of access: SableOS's, Android's and Flatpaks.
RowsPage {
    id: page

    property string permission
    property var androidApps: []
    property var portalApps: []
    // Counts up when a grant changes, so that the rows read them again.
    property int revision: 0
    readonly property var about: Permissions.describe(permission)

    function row(id, name, detail, on, fixed, act) {
        return {
            id: id,
            icon: detail === qsTr("Android app") ? "android" : "apps",
            title: name,
            detail: detail,
            on: on,
            busy: fixed,
            act: act
        };
    }

    function found() {
        const own = (Apps.getAllAppIds() || []).map(id => Apps.getApp(id)).filter(a => a && (a.permissions || []).indexOf(permission) >= 0).map(a => row(a.id, a.name || a.id, a.isProtected ? qsTr("Part of the system") : qsTr("SableOS app"), !!a.isProtected || Permissions.hasPermission(a.id, permission), !!a.isProtected, on => {
                Permissions.setPermission(a.id, permission, on, true);
                revision++;
            }));
        const android = androidApps.map(a => row("deckard." + a.pkg, a.label, qsTr("Android app"), !!a.granted, !!a.fixed, on => AndroidApps.setPermission(a.pkg, permission, on)));
        const names = {};
        for (const app of AppInstaller.flatpakApps())
            names[app.id] = app.name;
        const flatpak = portalApps.map(a => row(a.appId, names[a.appId] || a.appId, qsTr("Flatpak app"), !!a.granted, false, on => PortalPermissions.setPermission(a.appId, permission, on)));
        return own.concat(android, flatpak).sort((a, b) => a.title.localeCompare(b.title));
    }

    function warned() {
        return Access.shownOnly.indexOf(permission) < 0 ? [] : [
            {
                id: "shownOnly",
                icon: "alert",
                alert: true,
                note: true,
                title: qsTr("SableOS apps are not stopped yet"),
                detail: qsTr("The switch is kept, but only Android apps follow it for now.")
            }
        ];
    }

    objectName: "accessAppsPage"
    title: about.label
    emptyTitle: qsTr("No apps ask for this")
    rows: {
        revision;
        const apps = found();
        return apps.length === 0 ? [] : warned().concat(apps);
    }

    Component.onCompleted: {
        AndroidApps.loadPermissionApps(permission);
        PortalPermissions.load(permission);
    }

    Connections {
        target: PortalPermissions

        function onLoaded(permission, apps) {
            if (permission === page.permission)
                page.portalApps = apps;
        }
    }
    Connections {
        target: AndroidApps

        function onPermissionAppsLoaded(permission, apps) {
            if (permission === page.permission)
                page.androidApps = apps;
        }
        function onAppChanged(pkg) {
            AndroidApps.loadPermissionApps(page.permission);
        }
        function onAppRemoved(pkg) {
            AndroidApps.loadPermissionApps(page.permission);
        }
        function onFailed(pkg, action, error) {
            if (action !== "setPermission" || !page.androidApps.some(a => a.pkg === pkg))
                return;
            Notices.show(qsTr("Couldn't change that: %1").arg(error));
            AndroidApps.loadPermissionApps(page.permission);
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
