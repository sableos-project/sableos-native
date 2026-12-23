import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "sable/ui"

// Spaces: Work, a second set of some apps with their own data and files,
// encrypted with a PIN of its own. sabled keeps it.
ApplicationWindow {
    id: root

    property var work: ({
            made: false,
            on: false,
            apps: [],
            pause: "never",
            personal: false
        })
    property bool loaded: false
    property bool busy: false
    property string refusal
    property string problem
    property string _said
    property string route: typeof MARATHON_APP_ROUTE !== "undefined" ? MARATHON_APP_ROUTE : ""
    property string routeParams: typeof MARATHON_APP_ROUTE_PARAMS !== "undefined" ? MARATHON_APP_ROUTE_PARAMS : ""
    // The Work app that was asked for while Work was paused.
    property string wanted

    property var service: Service {
        name: "Work"
    }

    function refresh() {
        service.ask("State", "", [], json => {
            if (json !== root._said) {
                root._said = json;
                root.work = JSON.parse(json);
            }
            root.loaded = true;
            if (root.work.on && root.wanted) {
                const id = root.wanted;
                root.wanted = "";
                root.start(id);
            }
        }, () => root.problem = qsTr("Spaces did not start."));
    }

    // `done` gets "" or why not.
    function _secret(method, types, values, done) {
        busy = true;
        refusal = "";
        service.ask(method, types, values, why => {
            root.busy = false;
            root.refusal = why;
            root.refresh();
            if (done)
                done(why);
        }, () => {
            root.busy = false;
            root.refusal = qsTr("That did not work. Try again.");
            root.refresh();
        });
    }
    function make(pin) {
        _secret("Make", "s", [pin]);
    }
    function open(pin) {
        _secret("Open", "s", [pin]);
    }
    function changePin(old, next, done) {
        _secret("ChangePin", ["s", "s"], [old, next], done);
    }

    function _change(method, types, values) {
        problem = "";
        service.ask(method, types, values, refresh, () => {
            root.problem = qsTr("That was not done.");
            root.refresh();
        });
    }
    function pause() {
        wanted = "";
        refusal = "";
        _change("Pause", "", []);
    }
    function setApp(app, on) {
        _change("SetApp", ["s", "b"], [app.id, on]);
    }
    function setPause(pause) {
        _change("SetPause", "s", [pause]);
    }
    function setPersonal(on) {
        _change("SetPersonal", "b", [on]);
    }
    function remove() {
        refusal = "";
        _change("Remove", "", []);
    }
    function start(id) {
        Navigation.launchApp(id);
    }

    function openRoute(route, params) {
        if (route === "/app")
            wanted = JSON.parse(params || "{}").app || "";
    }

    appId: "spaces"
    Component.onCompleted: {
        openRoute(route, routeParams);
        refresh();
    }

    // Work pauses by itself.
    Timer {
        interval: 5000
        repeat: true
        running: Application.state === Qt.ApplicationActive
        triggeredOnStart: true
        onTriggered: if (root.loaded && !root.busy)
            root.refresh()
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
                text: !root.work.made ? qsTr("Spaces") : root.work.on ? qsTr("Work is on") : qsTr("Work is paused")
                icon.source: "image://theme/icon-l-people"
            }
        }
    }
    initialPage: Component {
        WorkPage {
            app: root
        }
    }
}
