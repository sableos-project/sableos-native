import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"

// Vault: private apps behind the phone's PIN, apps kept off the network and
// apps put away. The shell keeps the rules and enforces them
// (crates/marathon-shell-native/src/app_rules.rs).
ApplicationWindow {
    id: root

    property bool open: false
    property bool pin: true
    property bool loaded: false
    property bool busy: false
    property bool studying: false
    property var apps: []
    property var focusMode: ({
            on: false,
            apps: []
        })
    property var student: ({
            on: false,
            days: [],
            from: 0,
            to: 0,
            allowed: []
        })
    property string refusal
    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""
    // The app that was asked for while Vault was closed.
    property string wanted
    // It is paused, put away or not private: what can be done about it.
    signal kept(var app)

    property var service: Service {
        service: "org.marathonos.Shell"
        path: "/org/marathonos/Shell/Vault"
        iface: "org.marathonos.Shell.Vault1"
    }
    // Looks into Android apps (sable/crates/sabled/src/inspect.rs).
    property var inspector: Service {
        name: "Apps"
    }

    function refresh() {
        service.ask("State", "", [], json => {
            const state = JSON.parse(json);
            root.apps = state.apps;
            root.focusMode = state.focus;
            root.student = state.student;
            root.studying = state.studying;
            root.pin = state.pin;
            root.open = state.open;
            root.loaded = true;
            root._start();
        }, () => root.refusal = qsTr("Vault did not answer."));
    }

    function unlock(secret) {
        busy = true;
        refusal = "";
        service.ask("Open", "s", [secret], why => {
            root.busy = false;
            root.refusal = why;
            if (why === "")
                root.refresh();
        }, () => {
            root.busy = false;
            root.refusal = qsTr("The PIN could not be checked.");
        });
    }

    function lock() {
        wanted = "";
        service.ask("Close", "", [], refresh, refresh);
    }

    function set(app, rule, on) {
        service.ask("Set", ["s", "s", "b"], [app.id, rule, on], refresh, refresh);
    }

    function setModes(focus, student) {
        service.ask("SetModes", ["s", "s"], [JSON.stringify(focus), JSON.stringify(student)], refresh, refresh);
    }

    function start(app) {
        service.ask("Launch", "s", [app.id]);
    }

    function _start() {
        const app = open && wanted ? apps.find(a => a.id === wanted) : null;
        if (!app)
            return;
        wanted = "";
        if (app.private && !app.frozen && !app.paused)
            start(app);
        else
            Qt.callLater(kept, app);
    }

    function openRoute(route, params) {
        if (route === "/app")
            wanted = JSON.parse(params || "{}").app || "";
    }

    appId: "vault"
    Component.onCompleted: {
        openRoute(route, routeParams);
        refresh();
    }

    Connections {
        target: Qt.application

        // The phone may have been locked since, which closes Vault.
        function onStateChanged() {
            if (Application.state === Qt.ApplicationActive)
                root.refresh();
        }
    }
    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId !== root.appId)
                return;
            root.openRoute(route, JSON.stringify(params || {}));
            root.activate();
            root.refresh();
        }
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: root.open ? qsTr("Vault is open") : qsTr("Vault")
                icon.source: root.open ? "image://theme/icon-l-unlock" : "image://theme/icon-l-lock"
            }
        }
    }
    initialPage: Component {
        VaultPage {
            app: root
        }
    }
}
