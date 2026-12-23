pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.DBus 2.0
import "../BluetoothCodecs.js" as Codecs

// The codecs connected headphones share with the phone, to choose one by.
Page {
    id: page

    property string address
    property string deviceName
    property var codecs: []
    property bool loaded: false
    // The one asked for, until the headphones have switched to it.
    property string pending: ""

    // Replaced in tests.
    property var service: ({
            codecs: (address, done, failed) => bus.typedCall("Codecs", [
                    {
                        type: "s",
                        value: address
                    }
                ], done, failed),
            choose: (address, label, done, failed) => bus.typedCall("SetCodec", [
                    {
                        type: "s",
                        value: address
                    },
                    {
                        type: "s",
                        value: label
                    }
                ], done, failed)
        })

    function reload() {
        service.codecs(address, list => {
            codecs = Codecs.sorted(list);
            loaded = true;
            if (codecs.some(c => c.current && c.label === pending))
                pending = "";
        }, () => loaded = true);
    }

    function choose(label) {
        if (pending !== "")
            return;
        pending = label;
        giveUp.restart();
        service.choose(address, label, () => reload(), () => {
            pending = "";
            Notices.show(qsTr("The codec didn't change"));
        });
    }

    Component.onCompleted: reload()

    // The headphones stop and start again to switch.
    Timer {
        interval: 700
        repeat: true
        running: page.pending !== ""
        onTriggered: page.reload()
    }
    Timer {
        id: giveUp

        interval: 8000
        onTriggered: {
            if (page.pending === "")
                return;
            page.pending = "";
            Notices.show(qsTr("The headphones didn't take this codec"));
        }
    }

    DBusInterface {
        id: bus

        service: "org.marathonos.Shell"
        path: "/org/marathonos/Shell/Bluetooth"
        iface: "org.marathonos.Shell.Bluetooth1"
    }

    SilicaListView {
        id: list

        objectName: "codecs"
        anchors.fill: parent
        model: page.codecs

        header: PageHeader {
            title: qsTr("Bluetooth codec")
            description: page.deviceName
        }

        delegate: ListItem {
            id: item

            required property var modelData
            readonly property bool on: page.pending !== "" ? page.pending === modelData.label : modelData.current === true

            objectName: "codec-" + modelData.label
            contentHeight: Theme.itemSizeMedium
            Accessible.name: modelData.label + ", " + state.text
            onClicked: {
                if (!on)
                    page.choose(modelData.label);
            }

            Column {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                anchors.verticalCenter: parent.verticalCenter

                Label {
                    width: parent.width
                    text: item.modelData.label
                    truncationMode: TruncationMode.Fade
                    color: item.highlighted || item.on ? Theme.highlightColor : Theme.primaryColor
                }
                Label {
                    id: state

                    readonly property string about: Codecs.describe(item.modelData.label)

                    objectName: "state"
                    width: parent.width
                    text: !item.on ? about : page.pending !== "" ? qsTr("Switching…") : about !== "" ? qsTr("In use · %1").arg(about) : qsTr("In use")
                    truncationMode: TruncationMode.Fade
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: item.highlighted || item.on ? Theme.secondaryHighlightColor : Theme.secondaryColor
                }
            }
        }

        footer: InfoLabel {
            visible: page.codecs.length > 0
            text: qsTr("These are the codecs both the phone and the headphones have. Your choice is kept for these headphones.")
            font.pixelSize: Theme.fontSizeExtraSmall
        }

        ViewPlaceholder {
            enabled: page.loaded && page.codecs.length === 0
            text: qsTr("No codecs")
            hintText: qsTr("Connect headphones or a speaker first")
        }

        VerticalScrollDecorator {}
    }
}
