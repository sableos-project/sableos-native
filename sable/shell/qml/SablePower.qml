pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import Sailfish.Silica 1.0 as Silica

// The power button's menu as a band across the screen: lock, restart, power
// off and an emergency call. Lies in Marathon's PowerMenu, which shows, hides
// and does what is chosen. Restart and power off are asked again.
FocusScope {
    id: root

    objectName: "sablePower"

    // The PowerMenu around this.
    required property var menu
    readonly property var choices: {
        if (menu.pending !== "")
            return [
                {
                    "id": "cancel",
                    "glyph": "x",
                    "name": qsTr("Cancel")
                },
                {
                    "id": "confirm",
                    "glyph": menu.pending === "reboot" ? "arrow-clockwise" : "power",
                    "name": menu.pending === "reboot" ? qsTr("Restart") : qsTr("Power off")
                }
            ];
        return [
            {
                "id": "lock",
                "glyph": "lock-simple",
                "name": qsTr("Lock")
            },
            {
                "id": "reboot",
                "glyph": "arrow-clockwise",
                "name": qsTr("Restart")
            },
            {
                "id": "shutdown",
                "glyph": "power",
                "name": qsTr("Power off")
            },
            {
                "id": "emergency",
                "glyph": "phone-call",
                "name": qsTr("Emergency")
            }
        ];
    }
    property int at: 0
    // Shown once a key is used.
    property bool keyed: false

    function choose(id) {
        keyed = false;
        at = 0;
        if (id === "cancel") {
            menu.pending = "";
        } else if (id === "reboot" || id === "shutdown") {
            menu.pending = id;
        } else if (id === "confirm") {
            const action = menu.pending;
            menu.hide();
            if (action === "reboot")
                menu.rebootRequested();
            else
                menu.shutdownRequested();
        } else {
            menu.hide();
            if (id === "lock")
                menu.lockRequested();
            else
                Tasks.launchAppWithRoute("phone", "/emergency", "{}");
        }
    }

    function reset() {
        at = 0;
        keyed = false;
        if (menu.showing)
            forceActiveFocus();
    }

    anchors.fill: parent
    Component.onCompleted: reset()

    Connections {
        function onShowingChanged() {
            root.reset();
        }

        target: root.menu
    }

    Keys.onLeftPressed: {
        keyed = true;
        at = Math.max(0, at - 1);
    }
    Keys.onRightPressed: {
        keyed = true;
        at = Math.min(choices.length - 1, at + 1);
    }
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Select) {
            // Not by a press nobody has aimed.
            if (keyed && !event.isAutoRepeat)
                choose(choices[Math.min(at, choices.length - 1)].id);
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.fill: parent
        color: SableLook.black
        opacity: 0.6

        MouseArea {
            anchors.fill: parent
            onClicked: {
                root.menu.pending = "";
                root.menu.cancel();
            }
        }
    }

    Rectangle {
        objectName: "powerBand"
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: question.height + row.height
        color: SableLook.raised

        // A press on the band is not one beside it.
        MouseArea {
            anchors.fill: parent
        }
        Rectangle {
            width: parent.width
            height: SableLook.hairline
            color: SableLook.outline
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: SableLook.hairline
            color: SableLook.outline
        }

        Text {
            id: question

            objectName: "powerQuestion"
            width: parent.width
            height: visible ? implicitHeight : 0
            visible: root.menu.pending !== ""
            topPadding: SableLook.dp(16)
            horizontalAlignment: Text.AlignHCenter
            text: root.menu.pending === "reboot" ? qsTr("Restart the phone?") : qsTr("Power off the phone?")
            color: SableLook.ink
            font.family: Silica.Theme.fontFamilyHeading
            font.pixelSize: SableLook.dp(20)
            font.weight: Font.Light
        }

        Row {
            id: row

            anchors.bottom: parent.bottom
            width: parent.width
            height: SableLook.dp(112)

            Repeater {
                model: root.choices

                delegate: MouseArea {
                    id: choice

                    required property var modelData
                    required property int index
                    readonly property color tint: modelData.id === "emergency" ? SableLook.alert : SableLook.ink

                    objectName: "power-" + modelData.id
                    width: row.width / root.choices.length
                    height: row.height
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name
                    Accessible.onPressAction: root.choose(modelData.id)
                    onClicked: {
                        HapticManager.medium();
                        root.choose(modelData.id);
                    }

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: SableLook.dp(8)
                        color: choice.pressed ? SableLook.line : "transparent"
                        border.width: root.keyed && root.at === choice.index ? 2 * SableLook.hairline : 0
                        border.color: SableLook.accent
                    }
                    Column {
                        anchors.centerIn: parent
                        spacing: SableLook.dp(10)

                        GlyphIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            name: choice.modelData.glyph
                            size: SableLook.dp(30)
                            color: choice.tint
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: choice.modelData.name
                            color: choice.tint
                            font.family: Silica.Theme.fontFamily
                            font.pixelSize: SableLook.dp(15)
                        }
                    }
                }
            }
        }
    }
}
