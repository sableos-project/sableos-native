import QtQuick
import Sailfish.Silica 1.0
import "Hosts.js" as Hosts
import "ui"
import "ui/Look.js" as Look

// One saved host. The address may be typed as me@server:2222.
SablePage {
    id: page

    property var app
    property int index: -1
    readonly property var before: index >= 0 ? Hosts.read(app.hosts.value)[index] : {}
    property string problem

    objectName: "hostPage"
    onStatusChanged: if (status === PageStatus.Active)
        host.forceActiveFocus()

    function save() {
        const typed = Hosts.parse(host.text) || {
            host: host.text.trim()
        };
        const now = {
            name: name.text.trim(),
            host: typed.host,
            user: user.text.trim() || typed.user || "",
            port: Number(port.text || typed.port || 22)
        };
        problem = Hosts.problem(now);
        if (problem !== "")
            return;
        const list = Hosts.read(app.hosts.value);
        if (index >= 0)
            list[index] = now;
        else
            list.push(now);
        app.hosts.value = JSON.stringify(list);
        pageStack.pop();
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.index >= 0 ? qsTr("Host") : qsTr("New host")
    }
    Column {
        anchors.top: title.bottom
        width: parent.width

        Field {
            id: host

            objectName: "host"
            width: parent.width
            u: page.u
            label: qsTr("Address")
            hint: qsTr("192.168.1.20, or me@server")
            text: page.before.host || ""
            input.inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
            KeyNavigation.down: user
            onEntered: user.forceActiveFocus()
        }
        Field {
            id: user

            objectName: "user"
            width: parent.width
            u: page.u
            label: qsTr("User")
            text: page.before.user || ""
            input.inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
            KeyNavigation.up: host
            KeyNavigation.down: name
            onEntered: name.forceActiveFocus()
        }
        Field {
            id: name

            objectName: "name"
            width: parent.width
            u: page.u
            label: qsTr("Name in the list")
            text: page.before.name || ""
            KeyNavigation.up: user
            KeyNavigation.down: port
            onEntered: port.forceActiveFocus()
        }
        Field {
            id: port

            objectName: "port"
            width: parent.width
            u: page.u
            label: qsTr("Port")
            hint: "22"
            text: page.before.port && page.before.port !== 22 ? page.before.port : ""
            input.inputMethodHints: Qt.ImhDigitsOnly
            KeyNavigation.up: name
            onEntered: page.save()
        }
        Text {
            objectName: "problem"
            x: 16 * page.u
            width: parent.width - 2 * x
            topPadding: 8 * page.u
            wrapMode: Text.Wrap
            text: page.problem
            color: Look.alert
            font.family: Theme.fontFamily
            font.pixelSize: 15 * page.u
        }
    }
    ActionBar {
        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "save",
                icon: "check",
                name: qsTr("Save"),
                main: true
            }
        ]
        onPicked: page.save()
    }
}
