pragma ComponentBehavior: Bound

import QtQuick
import MarathonOS.Shell
import Sailfish.Silica as Silica

// Another call while one is up: hold the first and answer, end the first and
// answer, or decline. Over everything, locked or not.
Item {
    id: window

    // As Modem has them, the one in front first.
    readonly property var calls: {
        try {
            const list = JSON.parse(Modem.calls || "[]");
            return Array.isArray(list) ? list : [];
        } catch (e) {
            return [];
        }
    }
    readonly property var waiting: calls.find(c => c.state === "waiting") || null
    readonly property var first: calls.find(c => c.state !== "waiting") || null
    readonly property bool open: waiting !== null && first !== null
    // Gives a number's name; "" for a stranger.
    property var nameOf: number => ""
    property int current: 0
    property real now: Date.now()
    readonly property var answers: [
        {
            id: "hold",
            icon: "phone-pause",
            name: qsTr("Hold and answer"),
            detail: qsTr("%1 waits on hold").arg(shown(first)),
            fill: SableLook.call,
            ink: SableLook.black
        },
        {
            id: "end",
            icon: "phone-x",
            name: qsTr("End and answer"),
            detail: qsTr("Hangs up on %1").arg(shown(first)),
            fill: SableLook.outline,
            ink: SableLook.ink
        },
        {
            id: "decline",
            icon: "phone-disconnect",
            name: qsTr("Decline"),
            detail: "",
            fill: SableLook.danger,
            ink: SableLook.ink
        }
    ]

    signal closed

    function shown(call) {
        return !call ? "" : nameOf(call.number) || MPhoneNumber.format(call.number) || qsTr("Unknown caller");
    }

    function choose(id) {
        if (id === "decline")
            Modem.declineWaiting();
        else
            Modem.answerWaiting(id === "end");
    }

    function duration(ms) {
        const s = Math.max(0, Math.floor(ms / 1000));
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    visible: open
    onOpenChanged: {
        if (open) {
            current = 0;
            forceActiveFocus();
        } else {
            closed();
        }
    }

    Keys.onPressed: event => {
        switch (event.key) {
        case Qt.Key_Up:
            current = Math.max(0, current - 1);
            break;
        case Qt.Key_Down:
            current = Math.min(answers.length - 1, current + 1);
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            if (!event.isAutoRepeat)
                choose(answers[current].id);
        }
        event.accepted = true;
    }

    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: window.open && Display.screenOn
        onTriggered: window.now = Date.now()
    }
    Rectangle {
        anchors.fill: parent
        color: SableLook.black

        MouseArea {
            anchors.fill: parent
        }
    }

    // The call that is up.
    Rectangle {
        id: up

        y: Constants.statusBarHeight
        width: parent.width
        height: SableLook.dp(56)
        color: SableLook.raised

        Column {
            x: SableLook.dp(16)
            width: parent.width - 2 * x
            anchors.verticalCenter: parent.verticalCenter

            Text {
                objectName: "firstName"
                width: parent.width
                text: window.shown(window.first)
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: SableLook.ink
                font.family: Silica.Theme.fontFamily
                font.pixelSize: SableLook.dp(17)
            }
            Text {
                width: parent.width
                text: !window.first ? "" : window.first.state === "held" ? qsTr("On hold") : window.first.answeredMs > 0 ? window.duration(window.now - window.first.answeredMs) : qsTr("Calling…")
                color: SableLook.muted
                font.family: Silica.Theme.fontFamily
                font.pixelSize: SableLook.dp(14)
            }
        }
    }

    // Who else calls.
    Column {
        anchors {
            left: parent.left
            right: parent.right
            margins: SableLook.dp(16)
        }
        y: up.y + up.height + Math.max(SableLook.dp(8), (bars.y - up.y - up.height - height) * 0.45)
        spacing: SableLook.dp(4)

        Text {
            objectName: "waitingName"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: window.shown(window.waiting)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: SableLook.ink
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(30)
            font.weight: Font.Light
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: SableLook.dp(20)
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: qsTr("Also calling")
            color: SableLook.muted
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(16)
        }
    }
    Column {
        id: bars

        x: SableLook.dp(16)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: SableLook.dp(16)
        width: parent.width - 2 * x
        spacing: SableLook.dp(6)

        Repeater {
            model: window.answers

            Rectangle {
                id: bar

                required property var modelData
                required property int index

                objectName: "waiting-" + modelData.id
                width: bars.width
                height: SableLook.dp(50)
                color: modelData.fill
                border.width: index === window.current ? SableLook.dp(2) : 0
                border.color: SableLook.ink
                opacity: tap.pressed ? 0.7 : 1

                GlyphIcon {
                    id: glyph

                    x: SableLook.dp(16)
                    anchors.verticalCenter: parent.verticalCenter
                    name: bar.modelData.icon
                    size: SableLook.dp(24)
                    color: bar.modelData.ink
                }
                Text {
                    id: label

                    anchors {
                        left: glyph.right
                        leftMargin: SableLook.dp(14)
                        verticalCenter: parent.verticalCenter
                    }
                    text: bar.modelData.name
                    color: bar.modelData.ink
                    font.family: Silica.Theme.fontFamily
                    font.pixelSize: SableLook.dp(17)
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors {
                        left: label.right
                        leftMargin: SableLook.dp(12)
                        right: parent.right
                        rightMargin: SableLook.dp(14)
                        verticalCenter: parent.verticalCenter
                    }
                    horizontalAlignment: Text.AlignRight
                    text: bar.modelData.detail
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: bar.modelData.ink
                    font.family: Silica.Theme.fontFamily
                    font.pixelSize: SableLook.dp(13)
                }
                MouseArea {
                    id: tap

                    anchors.fill: parent
                    onClicked: window.choose(bar.modelData.id)
                    Accessible.role: Accessible.Button
                    Accessible.name: bar.modelData.name
                    Accessible.onPressAction: clicked(null)
                }
            }
        }
    }
}
