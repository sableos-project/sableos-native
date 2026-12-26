pragma ComponentBehavior: Bound

import QtQuick
import MarathonOS.Shell
import Sailfish.Silica 1.0 as Silica

// A call that rings, and one answered over the lock screen. Lies over
// Marathon's IncomingCallOverlay, which rings, answers and declines.
Rectangle {
    id: root

    required property var call
    readonly property bool ringing: call.isRinging
    readonly property bool unknown: call.callerName === ""

    // Declines, and opens the messages with the caller.
    function reply() {
        const number = call.callerNumber;
        const name = call.callerName;
        call.decline();
        NavigationRouter.navigateToDeepLink("messages", "conversation", {
            number: number,
            name: name
        });
    }

    function press(id) {
        switch (id) {
        case "decline":
            return call.decline();
        case "answer":
            return call.answer();
        case "silence":
            return call.silence();
        case "reply":
            return reply();
        case "speaker":
            return Modem.setSpeakerphone(!Modem.speakerphone);
        case "mute":
            return Modem.setCallMuted(!Modem.callMuted);
        case "keypad":
            return call.unlockRequested();
        case "end":
            HapticManager.medium();
            Modem.hangup();
        }
    }

    color: SableLook.black

    // Nothing beneath takes a touch.
    MouseArea {
        anchors.fill: parent
    }

    Column {
        id: who

        readonly property real room: small.y - Constants.statusBarHeight

        x: SableLook.dp(16)
        y: Constants.statusBarHeight + Math.max(SableLook.dp(6), (room - height) * 0.45)
        width: parent.width - 2 * x
        spacing: SableLook.dp(4)

        Rectangle {
            objectName: "face"
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(SableLook.dp(84), who.room - SableLook.dp(110))
            height: width
            visible: width >= SableLook.dp(40)
            color: SableLook.raised
            border.width: SableLook.hairline
            border.color: SableLook.line

            Text {
                anchors.centerIn: parent
                visible: !root.unknown
                text: root.call.initials
                color: SableLook.ink
                font.family: Silica.Theme.fontFamily
                font.pixelSize: parent.width * 0.36
            }
            GlyphIcon {
                anchors.centerIn: parent
                visible: root.unknown
                name: "user"
                size: parent.width * 0.5
                color: SableLook.ink
            }
        }
        Text {
            objectName: "callerTitle"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.call.title
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: SableLook.ink
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(30)
            font.weight: Font.Light
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: SableLook.dp(20)
            Accessible.role: Accessible.Heading
        }
        Text {
            objectName: "callerLine"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.ringing ? (root.unknown ? qsTr("Incoming call") : qsTr("Incoming, %1").arg(MPhoneNumber.format(root.call.callerNumber))) : root.call.duration(root.call.elapsed)
            elide: Text.ElideRight
            color: root.ringing ? SableLook.muted : SableLook.accent
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(17)
            font.features: ({
                    "tnum": 1
                })
        }
    }

    // What can be done besides, each a picture and its name.
    Row {
        id: small

        x: SableLook.dp(16)
        anchors.bottom: big.top
        anchors.bottomMargin: SableLook.dp(8)
        width: parent.width - 2 * x
        height: SableLook.dp(56)

        Repeater {
            id: smallKeys

            model: root.ringing ? [
                {
                    id: "silence",
                    icon: "bell-slash",
                    name: qsTr("Silence")
                },
                root.call.callerNumber !== "" && !SessionStore.isLocked ? {
                    id: "reply",
                    icon: "chat-circle-text",
                    name: qsTr("Decline and write")
                } : null].filter(k => k) : [
                {
                    id: "mute",
                    icon: "microphone-slash",
                    name: qsTr("Mute"),
                    on: Modem.callMuted
                },
                {
                    id: "speaker",
                    icon: "speaker-high",
                    name: qsTr("Speaker"),
                    on: Modem.speakerphone
                },
                {
                    id: "keypad",
                    icon: "dots-nine",
                    name: qsTr("Unlock for keypad")
                }
            ]

            MouseArea {
                id: key

                required property var modelData
                readonly property color tint: pressed || modelData.on ? SableLook.accent : SableLook.ink

                objectName: "ring-" + modelData.id
                width: small.width / smallKeys.count
                height: small.height
                onClicked: root.press(modelData.id)
                Accessible.role: Accessible.Button
                Accessible.name: modelData.name
                Accessible.checked: modelData.on === true
                Accessible.onPressAction: clicked(null)

                Column {
                    anchors.centerIn: parent
                    spacing: SableLook.dp(3)

                    GlyphIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        name: key.modelData.icon
                        size: SableLook.dp(24)
                        color: key.tint
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: key.modelData.name
                        color: key.tint
                        font.family: Silica.Theme.fontFamily
                        font.pixelSize: SableLook.dp(13)
                    }
                }
            }
        }
    }

    // Decline and answer side by side, or end.
    Row {
        id: big

        anchors.bottom: parent.bottom
        anchors.bottomMargin: Constants.safeAreaBottom
        width: parent.width
        height: SableLook.dp(60)

        Repeater {
            id: bigKeys

            model: root.ringing ? [
                {
                    id: "decline",
                    icon: "phone-disconnect",
                    name: qsTr("Decline"),
                    fill: SableLook.danger,
                    ink: SableLook.ink
                },
                {
                    id: "answer",
                    icon: "phone",
                    name: qsTr("Answer"),
                    fill: SableLook.call,
                    ink: SableLook.black
                }
            ] : [
                {
                    id: "end",
                    icon: "phone-disconnect",
                    name: qsTr("End call"),
                    fill: SableLook.danger,
                    ink: SableLook.ink
                }
            ]

            Rectangle {
                id: block

                required property var modelData

                objectName: "ring-" + modelData.id
                width: big.width / bigKeys.count
                height: big.height
                color: modelData.fill
                opacity: tap.pressed ? 0.7 : 1

                Row {
                    anchors.centerIn: parent
                    spacing: SableLook.dp(12)

                    GlyphIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: block.modelData.icon
                        size: SableLook.dp(26)
                        color: block.modelData.ink
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: block.modelData.name
                        color: block.modelData.ink
                        font.family: Silica.Theme.fontFamily
                        font.pixelSize: SableLook.dp(19)
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: tap

                    anchors.fill: parent
                    onClicked: root.press(block.modelData.id)
                    Accessible.role: Accessible.Button
                    Accessible.name: block.modelData.name
                    Accessible.onPressAction: clicked(null)
                }
            }
        }
    }
}
