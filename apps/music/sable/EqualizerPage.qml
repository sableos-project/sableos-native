pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import "Sound.js" as Sound
import "ui"
import "ui/Look.js" as Look

// The ten bands. Left and Right choose one, Up and Down move it, a digit too;
// a finger drags them.
SablePage {
    id: page

    property var sound
    property int band: 0

    objectName: "equalizerPage"
    steps: true
    onStatusChanged: if (status === PageStatus.Active)
        page.forceActiveFocus()

    function step(by) {
        const at = Sound.presets.findIndex(p => p.id === sound.preset);
        sound.choose(Sound.presets[(at + by + Sound.presets.length) % Sound.presets.length].id);
    }

    function choose() {
        menu.show(qsTr("Presets"), Sound.presets.map(p => ({
                    icon: p.id === sound.preset ? "check" : "music",
                    name: sound.presetName(p.id),
                    act: () => sound.choose(p.id)
                })));
    }

    keyed: event => {
        switch (event.key) {
        case Qt.Key_Left:
            band = Math.max(0, band - 1);
            return true;
        case Qt.Key_Right:
            band = Math.min(Sound.bands.length - 1, band + 1);
            return true;
        case Qt.Key_Up:
        case Qt.Key_Down:
            sound.setBand(band, sound.gains[band] + (event.key === Qt.Key_Up ? 1 : -1));
            return true;
        case Qt.Key_Space:
        case Qt.Key_E:
            sound.turn(!sound.on);
            return true;
        case Qt.Key_N:
            step(1);
            return true;
        case Qt.Key_P:
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Menu:
            choose();
            return true;
        case Qt.Key_F:
            sound.choose("flat");
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: qsTr("Equalizer")
        note: page.sound.on ? page.sound.presetName(page.sound.preset) : qsTr("Off")
    }
    Item {
        id: field

        anchors {
            top: title.bottom
            topMargin: 26 * page.u
            bottom: hint.top
            bottomMargin: 26 * page.u
        }
        x: 12 * page.u
        width: parent.width - 2 * x
        opacity: page.sound.on ? 1 : 0.5

        function y0(gain) {
            return height * (Sound.most - gain) / (2 * Sound.most);
        }

        Rectangle {
            y: field.y0(0)
            width: parent.width
            height: 1
            color: Look.outline
        }
        Row {
            anchors.fill: parent

            Repeater {
                model: Sound.bands

                Item {
                    id: slot

                    required property string modelData
                    required property int index
                    readonly property real gain: page.sound.gains[index]
                    readonly property bool lit: page.band === index

                    objectName: "band"
                    width: field.width / Sound.bands.length
                    height: field.height
                    Accessible.role: Accessible.Slider
                    Accessible.name: qsTr("%1 Hz, %2 dB").arg(modelData).arg(Sound.told(gain))

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 2 * page.u
                        height: parent.height
                        color: Look.line
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: Math.min(field.y0(0), field.y0(slot.gain))
                        width: 4 * page.u
                        height: Math.abs(field.y0(0) - field.y0(slot.gain))
                        color: Look.accent
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: field.y0(slot.gain) - height / 2
                        width: 26 * page.u
                        height: 14 * page.u
                        radius: 3 * page.u
                        color: slot.lit ? Look.accent : Look.raised
                        border.width: 1
                        border.color: slot.lit ? Look.accent : Look.muted
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: -22 * page.u
                        text: Sound.told(slot.gain)
                        color: slot.lit ? Look.accent : Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 13 * page.u
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: parent.height + 5 * page.u
                        text: slot.modelData
                        color: Look.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: 13 * page.u
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.topMargin: -20 * page.u
                        anchors.bottomMargin: -20 * page.u
                        preventStealing: true
                        onPressed: page.band = slot.index
                        onPositionChanged: mouse => page.sound.setBand(slot.index, Sound.most - (mouse.y - 20 * page.u) * 2 * Sound.most / field.height)
                    }
                }
            }
        }
    }
    Text {
        id: hint

        anchors {
            bottom: bar.top
            bottomMargin: 6 * page.u
        }
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: qsTr("Space on/off · arrows move a band · N next preset · F flat")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }
    ActionBar {
        id: bar

        objectName: "bar"
        anchors.bottom: parent.bottom
        width: parent.width
        u: page.u
        actions: [
            {
                id: "on",
                icon: "equalizer",
                name: page.sound.on ? qsTr("On") : qsTr("Off"),
                on: page.sound.on
            },
            {
                id: "presets",
                icon: "music",
                name: qsTr("Presets")
            },
            {
                id: "flat",
                icon: "undo",
                name: qsTr("Flat")
            }
        ]
        onPicked: id => id === "on" ? page.sound.turn(!page.sound.on) : id === "presets" ? page.choose() : page.sound.choose("flat")
    }
}
