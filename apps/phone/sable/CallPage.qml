pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "ui"
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed

// A call that is up: who, how long, and what can be done with it. With a
// second one both are rows, to swap or to join.
SablePage {
    id: page

    property var phone
    property bool muted: false
    property bool speaker: false
    property bool keypadOpen: false
    property string tones: ""
    property real now: Date.now()
    property real endedAt: 0

    // The one in front first, as the phone service has them.
    readonly property var calls: Phone.calls(Telephony.calls)
    readonly property bool two: endedAt === 0 && calls.length > 1
    readonly property bool joined: two && calls.every(c => c.state === "active")
    readonly property bool held: !two && phone.callState === "held"
    readonly property bool connected: phone.callState === "active" || phone.callState === "held"
    readonly property bool wide: width > height * 0.9

    function nameOf(number) {
        return number === phone.callNumber && phone.callName !== "" ? phone.callName : phone.contactName(number) || Phone.format(number) || qsTr("Unknown caller");
    }

    function statusOf(call) {
        if (call.state === "held")
            return qsTr("On hold");
        if (call.state === "waiting")
            return qsTr("Also calling");
        return call.answeredMs > 0 ? Phone.duration(Math.max(0, now - call.answeredMs) / 1000) : qsTr("Calling…");
    }

    readonly property string status: {
        if (endedAt > 0)
            return qsTr("Call ended, %1").arg(Phone.duration((endedAt - phone.callStartedAt) / 1000));
        if (held)
            return qsTr("On hold");
        if (phone.callState === "active" && phone.callStartedAt > 0)
            return Phone.duration(Math.max(0, now - phone.callStartedAt) / 1000);
        return qsTr("Calling…");
    }

    function sendTone(digit) {
        Telephony.sendDTMF(digit);
        tones += digit;
    }

    function pick(id) {
        switch (id) {
        case "mute":
            muted = !muted;
            Telephony.setCallMuted(muted);
            break;
        case "speaker":
            speaker = !speaker;
            Telephony.setSpeakerphone(speaker);
            break;
        case "keypad":
            keypadOpen = !keypadOpen;
            break;
        case "hold":
        case "swap":
            Telephony.holdCall();
            break;
        case "join":
            Telephony.mergeCalls();
            break;
        case "add":
            pageStack.push(Qt.resolvedUrl("AddCallPage.qml"), {
                desk: phone.desk
            });
        }
    }

    function end() {
        if (endedAt > 0)
            return;
        const last = calls.length < 2 || joined;
        Telephony.hangup();
        if (last)
            phone.closeCallPages();
    }

    objectName: "callPage"

    // Its letter does what a button says; with the keypad open the keys are
    // the digits printed on them.
    keyed: event => {
        if (event.isAutoRepeat || endedAt > 0 || (event.modifiers & Qt.ControlModifier))
            return false;
        const typed = event.text.toLowerCase();
        const digit = /^[0-9*#]$/.test(typed) ? typed : keypadOpen ? Printed.digit(typed) : "";
        if (digit !== "" && phone.callState === "active") {
            sendTone(digit);
            return true;
        }
        const action = [...controls.model, ...pair.model].find(a => a.key.toLowerCase() === typed || (typed === "k" && a.id === "keypad"));
        if (typed === "" || !action || action.off)
            return false;
        pick(action.id);
        return true;
    }

    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: page.status === PageStatus.Active && page.connected && page.endedAt === 0 && Application.state === Qt.ApplicationActive
        onTriggered: page.now = Date.now()
    }
    Connections {
        target: Telephony

        function onCallActionFailed() {
            Notices.show(qsTr("The network didn't allow that"));
        }
    }

    // One call.
    Item {
        id: one

        width: page.keypadOpen && page.wide ? parent.width / 2 : parent.width
        height: page.keypadOpen && !page.wide ? texts.height + 24 * page.u : controls.y - (pair.visible ? pair.height : 0)
        visible: !page.two

        Rectangle {
            id: face

            readonly property real room: one.height - texts.height - 36 * page.u

            objectName: "face"
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(12 * page.u, (one.height - height - texts.height - 12 * page.u) * 0.4)
            width: Math.min(84 * page.u, room)
            height: visible ? width : 0
            visible: !page.keypadOpen && room >= 40 * page.u
            color: Look.raised
            border.width: 1
            border.color: Look.line

            Text {
                anchors.centerIn: parent
                visible: text !== ""
                text: Phone.initials(page.phone.callName)
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: face.width * 0.36
            }
            SableIcon {
                anchors.centerIn: parent
                visible: Phone.initials(page.phone.callName) === ""
                name: "person"
                size: face.width * 0.5
            }
        }
        Column {
            id: texts

            x: 16 * page.u
            y: face.visible ? face.y + face.height + 12 * page.u : 12 * page.u
            width: parent.width - 2 * x
            spacing: 4 * page.u

            Text {
                objectName: "nameLabel"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: page.nameOf(page.phone.callNumber)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 30 * page.u
                font.weight: Font.Light
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 20 * page.u
                Accessible.role: Accessible.Heading
            }
            Text {
                objectName: "numberLabel"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: text !== ""
                text: page.tones !== "" && page.keypadOpen ? page.tones : page.phone.callName !== "" ? Phone.format(page.phone.callNumber) : ""
                elide: Text.ElideLeft
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * page.u
            }
            Text {
                objectName: "statusLabel"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: page.status
                color: page.held || page.endedAt > 0 ? Look.muted : Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 19 * page.u
                // Figures of one width keep the ticking time still.
                font.features: ({
                        "tnum": 1
                    })
            }
        }
    }

    // Two: the one spoken with, then the other.
    Column {
        objectName: "bothCalls"
        width: page.keypadOpen && page.wide ? parent.width / 2 : parent.width
        visible: page.two

        Repeater {
            model: page.two ? page.calls : []

            ListRow {
                required property var modelData
                required property int index

                objectName: "call-" + index
                width: parent.width
                contentHeight: 60 * page.u
                u: page.u
                icon: modelData.state === "held" ? "pause" : "call"
                iconColor: modelData.state === "active" ? Look.callText : Look.muted
                title: page.nameOf(modelData.number)
                detail: page.joined ? qsTr("Joined, %1").arg(page.statusOf(modelData)) : page.statusOf(modelData)
                detailColor: modelData.state === "active" ? Look.accent : Look.muted
                // Pressing the one on hold takes it up.
                onClicked: if (modelData.state === "held")
                    page.pick("swap")
            }
        }
    }

    // The tones, over the call on a tall page and beside it on a wide one.
    Grid {
        id: tonePad

        objectName: "tonePad"
        readonly property real room: page.wide ? controls.y : controls.y - one.height - pair.height

        x: page.wide ? parent.width / 2 : (parent.width - width) / 2
        y: page.wide ? 0 : one.height
        width: page.wide ? parent.width / 2 : Math.min(parent.width, 330 * page.u)
        visible: page.keypadOpen && page.endedAt === 0
        columns: 3

        Repeater {
            model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]

            MouseArea {
                id: tone

                required property string modelData

                objectName: "tone-" + modelData
                width: tonePad.width / 3
                height: Math.min(64 * page.u, tonePad.room / 4)
                onClicked: page.sendTone(modelData)
                Accessible.role: Accessible.Button
                Accessible.name: modelData
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    color: tone.pressed ? Look.accent : Look.black
                    border.width: 1
                    border.color: Look.line
                }
                Text {
                    anchors.centerIn: parent
                    text: tone.modelData
                    color: tone.pressed ? Look.black : Look.ink
                    font.family: Theme.fontFamily
                    font.pixelSize: 24 * page.u
                    font.weight: Font.Light
                }
            }
        }
    }

    // With two calls: swap them, or join them.
    CallKeys {
        id: pair

        objectName: "pair"
        anchors.bottom: controls.top
        width: page.keypadOpen && page.wide ? parent.width / 2 : parent.width
        height: visible ? 56 * page.u : 0
        visible: page.two && !page.joined
        u: page.u
        model: visible ? [
            {
                id: "swap",
                icon: "swap",
                name: qsTr("Swap"),
                key: "W"
            },
            {
                id: "join",
                icon: "join",
                name: qsTr("Join"),
                key: "J"
            }
        ] : []
        onPicked: id => page.pick(id)
    }
    CallKeys {
        id: controls

        objectName: "controls"
        anchors {
            bottom: endBar.top
            bottomMargin: 10 * page.u
        }
        width: parent.width
        height: 60 * page.u
        visible: page.endedAt === 0
        u: page.u
        model: [
            {
                id: "mute",
                icon: "mute",
                name: qsTr("Mute"),
                key: "M",
                on: page.muted
            },
            {
                id: "speaker",
                icon: "speaker",
                name: qsTr("Speaker"),
                key: "S",
                on: page.speaker
            },
            {
                id: "keypad",
                icon: "keypad",
                name: qsTr("Keypad"),
                key: "D",
                on: page.keypadOpen
            },
            {
                id: "hold",
                icon: page.held ? "play" : "pause",
                name: page.held ? qsTr("Resume") : qsTr("Hold"),
                key: "H",
                on: page.held,
                off: page.two || !page.connected
            },
            {
                id: "add",
                icon: "add-person",
                name: qsTr("Add call"),
                key: "A",
                off: page.two || !page.connected || page.phone.emergencyOnly
            }
        ]
        onPicked: id => page.pick(id)
    }
    Rectangle {
        id: endBar

        objectName: "endCall"
        x: 16 * page.u
        anchors {
            bottom: parent.bottom
            bottomMargin: 14 * page.u
        }
        width: parent.width - 2 * x
        height: 48 * page.u
        color: endTap.pressed ? Look.alert : Look.danger
        opacity: page.endedAt > 0 ? 0.4 : 1

        Row {
            anchors.centerIn: parent
            spacing: 12 * page.u

            SableIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: "call-end"
                size: 26 * page.u
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: page.joined ? qsTr("End both") : qsTr("End call")
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 18 * page.u
                font.weight: Font.DemiBold
            }
        }
        MouseArea {
            id: endTap

            anchors.fill: parent
            onClicked: page.end()
            Accessible.role: Accessible.Button
            Accessible.name: page.joined ? qsTr("End both") : qsTr("End call")
            Accessible.onPressAction: clicked(null)
        }
    }
}
