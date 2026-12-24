pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Sound.js" as Sound
import "ui"
import "ui/Look.js" as Look

// Where sound plays, and the equalizer.
SablePage {
    id: page

    property var sound
    readonly property var icons: ({
            "speaker": "speaker",
            "headphones": "headphones",
            "usb": "usb",
            "bluetooth": "bluetooth"
        })
    readonly property var names: ({
            "speaker": qsTr("This phone"),
            "headphones": qsTr("Headphone jack"),
            "usb": qsTr("USB"),
            "bluetooth": qsTr("Bluetooth")
        })

    objectName: "soundPage"
    steps: true
    onStatusChanged: if (status === PageStatus.Active)
        page.forceActiveFocus()

    function rows() {
        return [...column.children].filter(c => c.objectName.endsWith("Row"));
    }
    function move(by) {
        const all = rows();
        const next = all[Math.max(0, Math.min(all.length - 1, all.findIndex(r => r.activeFocus) + by))];
        next.forceActiveFocus();
        const at = next.mapToItem(column, 0, 0).y;
        flick.contentY = Math.max(0, Math.min(at, Math.max(flick.contentY, at + next.height - flick.height)));
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Up:
            move(event.key === Qt.Key_Down ? 1 : -1);
            return true;
        case Qt.Key_E:
            sound.turn(!sound.on);
            return true;
        }
        return false;
    }

    // Something plugged in or paired while the page is open.
    Timer {
        interval: 2500
        repeat: true
        triggeredOnStart: true
        running: page.status === PageStatus.Active && Application.state === Qt.ApplicationActive
        onTriggered: page.sound.look()
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Sound")
    }
    Flickable {
        id: flick

        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        contentHeight: column.height
        clip: true

        Column {
            id: column

            width: parent.width

            ListHeading {
                width: parent.width
                u: page.u
                text: qsTr("Plays through")
            }
            Repeater {
                model: page.sound.outputs

                ListRow {
                    id: output

                    required property var modelData

                    objectName: "outputRow"
                    width: column.width
                    u: page.u
                    lead: 56
                    strong: modelData.used
                    title: modelData.name
                    detail: page.names[modelData.kind] || ""
                    trailing: modelData.used ? qsTr("In use") : ""
                    trailingColor: Look.accent
                    onClicked: page.sound.use(modelData.id)

                    SableIcon {
                        x: 16 * page.u
                        y: (output.contentHeight - height) / 2
                        name: page.icons[output.modelData.kind] || "speaker"
                        size: 24 * page.u
                        color: output.modelData.used ? Look.accent : Look.ink
                    }
                }
            }
            ListHeading {
                width: parent.width
                u: page.u
                text: qsTr("Equalizer")
            }
            ToggleRow {
                objectName: "equalizerRow"
                width: parent.width
                u: page.u
                opens: true
                on: page.sound.on
                title: page.sound.presetName(page.sound.preset)
                detail: qsTr("For everything the phone plays")
                onToggled: on => page.sound.turn(on)
                onOpened: pageStack.push(Qt.resolvedUrl("EqualizerPage.qml"), {
                    sound: page.sound
                })
            }
            Text {
                x: 16 * page.u
                width: parent.width - 2 * x
                topPadding: 12 * page.u
                wrapMode: Text.Wrap
                text: page.sound.fault !== "" ? page.sound.fault : qsTr("Off, sound reaches your headphones untouched.")
                color: page.sound.fault !== "" ? Look.alert : Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 14 * page.u
                bottomPadding: 12 * page.u
            }
            ListHeading {
                width: parent.width
                u: page.u
                text: qsTr("Bluetooth")
            }
            ToggleRow {
                objectName: "ldacRow"
                width: parent.width
                u: page.u
                on: page.sound.bestLdac
                title: qsTr("LDAC at its best")
                detail: qsTr("For headphones with LDAC, close to the phone")
                onToggled: on => page.sound.setBestLdac(on)
            }
        }
    }
}
