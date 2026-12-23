import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "sable/ui"

// Print To Go: the phone as a printer for the computers on its Wi-Fi. sabled
// is the printer; this turns it on and shows what was printed.
ApplicationWindow {
    id: root

    property var printer: ({
            on: false,
            off: "owner",
            name: "",
            left: 0,
            coming: null,
            prints: []
        })
    property bool loaded: false
    property bool busy: false
    property string problem
    property var service: Service {
        name: "Print"
    }

    function refresh() {
        service.ask("State", "", [], json => {
            // Lists keep their place when nothing changed.
            if (json !== _said) {
                _said = json;
                root.printer = JSON.parse(json);
            }
            root.loaded = true;
            root.problem = "";
        }, () => root.problem = qsTr("Print To Go did not start."));
    }
    property string _said

    function turn(on) {
        if (busy)
            return;
        busy = true;
        const done = () => {
            root.busy = false;
            root.refresh();
        };
        service.ask("Turn", "b", [on], done, done);
    }
    function remove(print) {
        service.ask("Remove", "s", [print.name], refresh, refresh);
    }
    function read(print) {
        Navigation.launchAppWithRoute("reader", "/book", JSON.stringify({
            path: print.path
        }));
    }

    appId: "printtogo"
    Component.onCompleted: refresh()

    Timer {
        interval: 2000
        repeat: true
        running: Application.state === Qt.ApplicationActive
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    cover: Component {
        CoverBackground {
            CoverPlaceholder {
                text: root.printer.on ? qsTr("Printer on") : qsTr("Printer off")
                icon.source: "image://theme/icon-l-document"
            }
        }
    }
    initialPage: Component {
        PrintPage {
            app: root
        }
    }
}
