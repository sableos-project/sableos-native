import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

// Android as a whole: is it on, its apps, and Google's services for them.
RowsPage {
    id: page

    readonly property var runtime: AndroidApps.runtime || ({})
    readonly property string runState: runtime.state || "stopped"
    readonly property bool stopped: runState === "stopped"
    readonly property var google: AndroidApps.googleServices || ({})

    function stateDetail() {
        if (stopped)
            return qsTr("Starts when you open one of its apps");
        const memory = runtime.memoryBytes || 0;
        return memory > 0 ? qsTr("Using %1 of memory").arg(Logic.dataSize(memory)) : "";
    }

    function version() {
        const lines = [runtime.androidVersion ? qsTr("Android %1").arg(runtime.androidVersion) : "", runState === "running" ? qsTr("running for %1").arg(Logic.duration(runtime.uptimeSeconds)) : ""];
        Notices.show(lines.filter(l => l).join(", "));
    }

    objectName: "androidPage"
    title: qsTr("Android apps")
    rows: [
        {
            id: "state",
            icon: "android",
            lit: !page.stopped,
            title: Logic.androidState(page.runState),
            detail: page.stateDetail()
        },
        {
            id: "keep",
            icon: "power",
            title: qsTr("Keep ready"),
            detail: qsTr("Uses a gigabyte of memory or more"),
            on: !!page.runtime.startAtLogin,
            act: on => AndroidApps.setStartAtLogin(on)
        },
        {
            id: "apps",
            icon: "apps",
            title: qsTr("Apps"),
            detail: qsTr("%n installed. Access, size, battery", "", AndroidApps.apps.length),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/AndroidAppsPage.qml"))
        },
        !page.stopped && page.google.installed ? {
            id: "google",
            icon: "google",
            title: qsTr("Google services"),
            detail: page.google.enabled ? (page.google.accounts || []).length > 0 ? page.google.accounts.join(", ") : qsTr("On, no Google account needed") : qsTr("Off"),
            act: () => pageStack.push(Qt.resolvedUrl("GooglePage.qml"))
        } : null,
        {
            id: "special",
            icon: "key",
            title: qsTr("Special access"),
            detail: qsTr("All files, installing apps, alarms and more"),
            act: () => pageStack.push(Qt.resolvedUrl("../pages/AndroidAccessListPage.qml"))
        }
    ].filter(r => r)
    more: [stopped ? {
            icon: "play",
            name: qsTr("Start Android"),
            key: "S",
            act: () => AndroidApps.start()
        } : {
            icon: "stop",
            name: qsTr("Stop Android"),
            key: "S",
            act: () => page.sheet.ask(qsTr("Stop Android?"), qsTr("Its open apps close, and their messages wait until it starts again."), qsTr("Stop"), () => AndroidApps.stop())
        }, runState === "running" ? {
            icon: "refresh",
            name: qsTr("Restart Android"),
            key: "R",
            act: () => page.sheet.ask(qsTr("Restart Android?"), qsTr("Its open apps close."), qsTr("Restart"), () => AndroidApps.restart())
        } : null, !stopped && runtime.androidVersion ? {
            icon: "info",
            name: qsTr("Version"),
            act: () => page.version()
        } : null, runState === "running" || stopped ? {
            icon: "delete",
            name: qsTr("Reset Android"),
            act: () => page.sheet.ask(qsTr("Reset Android?"), qsTr("Removes every Android app with its accounts, messages and downloads. Your SableOS apps and files stay."), qsTr("Reset"), () => AndroidApps.resetAndroid())
        } : null]

    Component.onCompleted: {
        AndroidApps.refresh();
        AndroidApps.loadGoogleServices();
    }
    onRunStateChanged: if (runState === "running")
        AndroidApps.loadGoogleServices()

    // What it uses moves while the page is open.
    Timer {
        interval: 5000
        repeat: true
        running: page.status === PageStatus.Active && Application.state === Qt.ApplicationActive
        onTriggered: AndroidApps.refreshRuntime()
    }
    Connections {
        target: AndroidApps

        function onDone(pkg, action) {
            if (action === "reset")
                Notices.show(qsTr("Android reset"));
        }
        function onFailed(pkg, action, error) {
            if (pkg === "")
                Notices.show(qsTr("Couldn't do that: %1").arg(error));
        }
    }
}
