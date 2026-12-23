pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// The printer's switch, how to find it from a computer, and what was
// printed. Space turns it, Enter opens a print, D removes one.
SablePage {
    id: page

    property var app
    readonly property var printer: app.printer
    readonly property var prints: printer.prints

    objectName: "printPage"

    function state() {
        if (app.problem !== "")
            return app.problem;
        if (app.busy)
            return printer.on ? qsTr("Turning off") : qsTr("Turning on");
        if (printer.coming !== null)
            return qsTr("Receiving %1").arg(printer.coming);
        if (printer.on)
            return printer.left === 1 ? qsTr("Turns off in 1 minute if nothing is printed") : qsTr("Turns off in %1 minutes if nothing is printed").arg(printer.left);
        switch (printer.off) {
        case "wifi":
            return qsTr("Connect to Wi-Fi first");
        case "idle":
            return qsTr("Turned off: nothing was printed for 10 minutes");
        case "fault":
            return qsTr("It could not start");
        }
        return qsTr("Computers on this Wi-Fi can print to the phone");
    }

    function size(bytes) {
        return bytes < 1e6 ? qsTr("%1 KB").arg(Math.max(1, Math.round(bytes / 1e3))) : qsTr("%1 MB").arg((bytes / 1e6).toFixed(1));
    }

    function when(seconds) {
        const date = new Date(seconds * 1000);
        const today = date.toDateString() === new Date().toDateString();
        return today ? date.toLocaleTimeString(Qt.locale(), "HH:mm") : date.toLocaleDateString(Qt.locale(), "d MMM");
    }

    function actions(print) {
        return [
            {
                icon: "open-book",
                name: qsTr("Open"),
                act: () => app.read(print)
            },
            {
                icon: "delete",
                name: qsTr("Delete"),
                act: () => app.remove(print)
            }
        ];
    }

    keyed: event => {
        const row = list.activeFocus ? prints[list.currentIndex] : null;
        switch (event.key) {
        case Qt.Key_Space:
            app.turn(!printer.on);
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (!row)
                app.turn(!printer.on);
            return true;
        case Qt.Key_Down:
            if (list.activeFocus || list.count === 0)
                return false;
            list.currentIndex = 0;
            list.forceActiveFocus();
            list.currentItem.forceActiveFocus();
            return true;
        case Qt.Key_Up:
            page.forceActiveFocus();
            return true;
        case Qt.Key_D:
        case Qt.Key_Backspace:
            if (row) {
                app.remove(row);
                page.forceActiveFocus();
            }
            return true;
        case Qt.Key_Menu:
            if (row)
                menu.show(row.name, actions(row));
            else
                help.visible = !help.visible;
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Print To Go")
    }
    ToggleRow {
        id: power

        objectName: "power"
        anchors.top: title.bottom
        width: parent.width
        contentHeight: 64 * page.u
        u: page.u
        title: page.printer.on ? page.printer.name : qsTr("Printer")
        detail: page.state()
        detailColor: page.app.problem !== "" || (!page.printer.on && ["wifi", "fault"].includes(page.printer.off)) ? Look.alert : page.printer.on ? Look.accent : Look.muted
        on: page.printer.on
        onToggled: on => page.app.turn(on)
        Keys.onSpacePressed: page.app.turn(!page.printer.on)
    }
    Item {
        anchors {
            top: power.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true

        SilicaListView {
            id: list

            objectName: "prints"
            anchors.fill: parent
            visible: !help.shown
            model: page.prints
            currentIndex: -1
            header: ListHeading {
                u: page.u
                width: list.width
                visible: list.count > 0
                height: visible ? 26 * page.u : 0
                text: qsTr("Printed, in Documents")
            }
            delegate: ListRow {
                required property var modelData

                objectName: "printRow"
                width: list.width
                u: page.u
                lead: 56
                title: modelData.name.replace(/( \d{4}-\d\d-\d\d \d{4})?( \(\d+\))?\.pdf$/, "")
                detail: page.size(modelData.size)
                trailing: page.when(modelData.time)
                onClicked: page.app.read(modelData)
                onMenuRequested: page.menu.show(title, page.actions(modelData))

                SableIcon {
                    x: 16 * page.u
                    anchors.verticalCenter: parent.verticalCenter
                    name: "pdf"
                    size: 26 * page.u
                    color: Look.muted
                }
            }
        }
        // How to print, until something was; Menu shows it again.
        Column {
            id: help

            readonly property bool shown: visible

            objectName: "help"
            visible: page.app.loaded && page.prints.length === 0
            x: 16 * page.u
            y: 14 * page.u
            width: parent.width - 2 * x
            spacing: 12 * page.u

            Repeater {
                model: [[qsTr("Windows"), qsTr("Settings, Printers & scanners, Add device")], [qsTr("Mac"), qsTr("System Settings, Printers & Scanners, Add Printer")], [qsTr("Linux"), qsTr("It is in the list of printers by itself")]]

                Column {
                    id: way

                    required property var modelData

                    width: help.width

                    Text {
                        text: way.modelData[0]
                        color: Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 16 * page.u
                    }
                    Text {
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: way.modelData[1]
                        color: Look.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: 14 * page.u
                    }
                }
            }
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                text: qsTr("The computer and the phone need to be on the same Wi-Fi. While the printer is on, anyone on that Wi-Fi can print to it.")
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * page.u
            }
        }
    }
}
