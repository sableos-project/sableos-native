import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "../sable/ui/Printed.js" as Printed

Page {
    id: root

    property var phone
    property bool muted: false
    property bool speaker: false
    property bool keypadOpen: false
    property string tones: ""
    property real now: Date.now()
    property real endedAt: 0

    readonly property bool connected: phone.callState === "active"
    readonly property string callStatus: {
        if (endedAt > 0)
            return Phone.duration((endedAt - phone.callStartedAt) / 1000);
        if (connected && phone.callStartedAt > 0)
            return Phone.duration((now - phone.callStartedAt) / 1000);
        if (phone.callState === "held")
            return qsTr("On hold");
        return qsTr("Calling…");
    }
    // Square and landscape: the open keypad goes beside the call, as in the dialer.
    readonly property bool keypadBeside: keypadOpen && width > height
    readonly property real sideWidth: keypadBeside ? width - keypad.naturalWidth * keypad.scale - Theme.horizontalPageMargin : width
    readonly property real column: Math.round((sideWidth - 2 * Theme.paddingLarge) / 3)

    function sendTone(digit) {
        Telephony.sendDTMF(digit);
        tones += digit;
    }

    // M mutes, S is the speaker, D or K the keypad, whose digits then come
    // from the keys they are printed on; with Alt always.
    Keys.onPressed: event => {
        if (event.isAutoRepeat || root.endedAt > 0)
            return;
        const typed = event.text.toLowerCase();
        const digit = /^[0-9*#]$/.test(typed) ? typed : root.keypadOpen ? Printed.digit(typed) : "";
        if (digit !== "" && root.connected)
            sendTone(digit);
        else if (typed === "m")
            muteButton.clicked(null);
        else if (typed === "s")
            speakerButton.clicked(null);
        else if (typed === "d" || typed === "k")
            root.keypadOpen = !root.keypadOpen;
        else
            return;
        event.accepted = true;
    }

    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: root.status === PageStatus.Active && root.connected && Application.state === Qt.ApplicationActive
        onTriggered: root.now = Date.now()
    }

    // Who the call is with: in the room above the controls, or at the top
    // while the keypad is open.
    Column {
        id: info

        x: Theme.horizontalPageMargin
        y: root.keypadOpen ? Theme.paddingLarge : Math.max(Theme.paddingLarge, (controls.y - height) * 0.38)
        width: root.sideWidth - 2 * Theme.horizontalPageMargin
        spacing: Theme.paddingSmall

        CallerAvatar {
            id: avatar

            // What the room above the controls leaves beside the text.
            readonly property real fit: controls.y - texts.height - 4 * Theme.paddingLarge

            objectName: "callerAvatar"
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.round(Math.min(root.width * 0.3, root.height * 0.3, fit))
            height: width
            visible: !root.keypadOpen && fit >= Theme.itemSizeMedium
            name: root.phone.callName
        }
        Item {
            width: 1
            height: Theme.paddingLarge
            visible: avatar.visible
        }
        Column {
            id: texts

            width: parent.width
            spacing: Theme.paddingSmall

            Label {
                objectName: "nameLabel"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.phone.callName || Phone.format(root.phone.callNumber)
                font.pixelSize: Theme.fontSizeExtraLarge
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                Accessible.role: Accessible.Heading
            }
            Label {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: text.length > 0
                text: root.keypadOpen && root.tones.length > 0 ? root.tones : root.phone.callName ? Phone.format(root.phone.callNumber) : ""
                color: Theme.secondaryColor
                elide: Text.ElideLeft
            }
            Label {
                objectName: "statusLabel"
                width: parent.width
                topPadding: root.keypadOpen ? 0 : Theme.paddingLarge
                horizontalAlignment: Text.AlignHCenter
                text: root.callStatus
                color: Theme.highlightColor
                font.pixelSize: Theme.fontSizeHuge
                font.weight: Font.ExtraLight
                // The call timer ticks: figures of one width keep it still.
                font.features: ({
                        "tnum": 1
                    })
                Accessible.name: root.connected || root.endedAt > 0 ? qsTr("Call duration %1").arg(text) : text
            }
            Label {
                objectName: "endedLabel"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: root.endedAt > 0
                text: qsTr("Call ended")
                color: Theme.highlightColor
                font.pixelSize: Theme.fontSizeLarge
            }
        }
    }

    Keypad {
        id: keypad

        readonly property real naturalWidth: 3 * _buttonWidth + 2 * _horizontalSpacing

        objectName: "dtmfKeypad"
        anchors {
            right: parent.right
            rightMargin: root.keypadBeside ? Theme.horizontalPageMargin : 0
            bottom: root.keypadBeside ? parent.bottom : controls.top
            bottomMargin: root.keypadBeside ? (root.height - implicitHeight) / 2 : Theme.paddingLarge
        }
        width: root.keypadBeside ? naturalWidth : root.width
        visible: root.keypadOpen
        // Beside the call: the height, up to half the width. Under the caller:
        // the room above the controls, up to most of the width.
        scale: root.keypadBeside ? Math.min((root.height - 2 * Theme.paddingLarge) / implicitHeight, root.width * 0.5 / naturalWidth) : Math.min((controls.y - info.y - info.height - 3 * Theme.paddingLarge) / implicitHeight, root.width * 0.7 / naturalWidth)
        transformOrigin: root.keypadBeside ? Item.Right : Item.Bottom
        vanityDialNumbersVisible: false
        onClicked: number => root.sendTone(number)
    }

    // The controls in a thumb's reach, End call under them.
    Row {
        id: controls

        x: Math.round((root.sideWidth - width) / 2)
        anchors {
            bottom: endCallButton.top
            bottomMargin: Theme.paddingLarge
        }
        visible: root.endedAt === 0

        CallButton {
            id: speakerButton

            name: "speaker"
            width: root.column
            checkable: true
            checked: root.speaker
            icon: "image://theme/icon-m-speaker"
            text: qsTr("Speaker")
            onClicked: {
                root.speaker = !root.speaker;
                Telephony.setSpeakerphone(root.speaker);
            }
        }
        CallButton {
            name: "keypad"
            width: root.column
            checked: root.keypadOpen
            icon: "image://theme/icon-m-dialpad"
            text: qsTr("Keypad")
            onClicked: root.keypadOpen = !root.keypadOpen
        }
        CallButton {
            id: muteButton

            name: "mute"
            width: root.column
            checkable: true
            checked: root.muted
            icon: "image://theme/icon-m-mic-mute"
            text: qsTr("Mute")
            onClicked: {
                root.muted = !root.muted;
                Telephony.setCallMuted(root.muted);
            }
        }
    }

    CallButton {
        id: endCallButton

        name: "endCall"
        x: Math.round((root.sideWidth - width) / 2)
        anchors {
            bottom: parent.bottom
            bottomMargin: 2 * Theme.paddingLarge
        }
        width: root.column
        size: Theme.itemSizeExtraLarge
        color: Phone.endCallColor
        enabled: root.endedAt === 0
        icon: "image://theme/icon-m-end-call"
        text: qsTr("End call")
        onClicked: {
            Telephony.hangup();
            root.phone.closeCallPages();
        }
    }
}
