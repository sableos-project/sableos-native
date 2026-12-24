import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Agenda.js" as Agenda
import "sable/ui"

// Tasks: what there is to do, by day. sabled keeps the list and reminds.
ApplicationWindow {
    id: root

    property var tasks: []
    property bool loaded: false
    property string problem
    property date today: new Date()
    property var service: Service {
        name: "Tasks"
    }
    readonly property int dueNow: tasks.filter(t => !t.done && t.due && Agenda.days(today, Agenda.day(t.due)) <= 0).length

    function refresh() {
        today = new Date();
        service.ask("List", "", [], json => {
            root.tasks = JSON.parse(json);
            root.loaded = true;
        }, () => root.problem = qsTr("The task list did not open."));
    }
    function _change(method, types, values) {
        problem = "";
        service.ask(method, types, values, () => root.refresh(), () => {
            root.problem = qsTr("That was not saved.");
            root.refresh();
        });
    }
    function save(task) {
        _change("Save", "s", [JSON.stringify(task)]);
    }
    function tick(task) {
        _change("Tick", ["t", "b"], [task.id, !task.done]);
    }
    function remove(task) {
        _change("Remove", ["t"], [task.id]);
    }
    function clearDone() {
        _change("ClearDone", "", []);
    }

    // "/new" with a text: it waits in the entry line for Enter.
    function openRoute(name, paramsJson) {
        if (name !== "/new")
            return;
        let text = "";
        try {
            text = String(JSON.parse(paramsJson || "{}").text || "").trim();
        } catch (e) {}
        const first = pageStack.find(p => !pageStack.previousPage(p));
        if (pageStack.currentPage !== first)
            pageStack.pop(first, PageStackAction.Immediate);
        first.write(text);
    }

    appId: "tasks"
    Component.onCompleted: {
        refresh();
        if (typeof MARATHON_APP_ROUTE !== "undefined")
            openRoute(MARATHON_APP_ROUTE, MARATHON_APP_ROUTE_PARAMS);
    }

    Connections {
        target: typeof NavigationRouter !== "undefined" ? NavigationRouter : null
        ignoreUnknownSignals: true

        function onDeepLinkRequested(appId, route, params) {
            if (appId !== root.appId)
                return;
            root.activate();
            root.openRoute(route, JSON.stringify(params || {}));
        }
    }

    // Another day may have begun, and a reminder may have brought them here.
    Connections {
        target: Qt.application
        function onStateChanged() {
            if (Application.state === Qt.ApplicationActive)
                root.refresh();
        }
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: root.dueNow === 0 ? qsTr("Nothing due today") : root.dueNow === 1 ? qsTr("1 task today") : qsTr("%1 tasks today").arg(root.dueNow)
                icon.source: "image://theme/icon-l-checkmark"
            }
        }
    }
    initialPage: Component {
        TasksPage {
            app: root
        }
    }
}
