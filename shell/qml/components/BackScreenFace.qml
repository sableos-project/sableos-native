pragma ComponentBehavior: Bound
import QtQuick
import "../ui/PhosphorGlyphs.js" as Phosphor

// What the small screen on a phone's back shows, drawn by a process of its own
// (shell/src/services/backscreen.cpp) from what BackScreenKeeper.qml says: the
// time, with a notification or the music under it, or who calls. Black where
// it can be: the pixels there are off. The words come translated.
Rectangle {
    id: face

    // time, date, battery, percent, charging; face ("hands", "stacked" or the
    // plain one), at [hour, minute], weather; and one or none of
    // call {name, line, hint, icon, answers}, which is an alarm's too, note {app, title, body, more}, media {title, artist, playing}.
    // Not an Item's own `state`, which is a string.
    property var content: ({})
    readonly property var call: content.call || null
    readonly property var note: call ? null : content.note || null
    readonly property var media: call || note ? null : content.media || null
    readonly property bool bare: !note && !media
    // A face of its own while there is nothing else to tell.
    readonly property string dial: bare && content.at && ["hands", "stacked"].includes(content.face) ? content.face : ""
    readonly property bool touchEnabled: content.touchEnabled === true
    // Its glass is 410 x 502 with round corners of about a fifth of that.
    readonly property real u: width / 410
    // The picture moves a little with each minute, so none of it burns in.
    property int minute: 0
    readonly property int drift: minute % 4

    // What a call's buttons ask for.
    readonly property int holdFor: 450

    signal touched(string what)

    // This is invoked only by the rear renderer's dedicated raw reader.
    // Coordinates are panel-normalized; dispatch actions locally, never
    // synthesize global mouse, touchscreen, keyboard or Wayland events.
    // `held` is for how many milliseconds the finger was there.
    function tapAt(nx, ny, held) {
        if (!touchEnabled || !Number.isFinite(nx) || !Number.isFinite(ny) || nx < 0 || nx > 1 || ny < 0 || ny > 1)
            return;
        const point = Qt.point(nx * Math.max(0, width - 1), ny * Math.max(0, height - 1));
        if (media) {
            for (const button of [previousButton, playButton, nextButton]) {
                if (button.visible && button.contains(button.mapFromItem(face, point.x, point.y))) {
                    touched(button.what);
                    return;
                }
            }
        }
        if (call && call.answers) {
            for (let i = 0; i < answers.count; i++) {
                const button = answers.itemAt(i);
                if (button.contains(button.mapFromItem(face, point.x, point.y))) {
                    if (held >= holdFor)
                        touched(button.modelData.what);
                    return;
                }
            }
        }
        touched("tap");
    }

    component Glyph: Text {
        property string name

        text: Phosphor.Glyphs[name] || ""
        font.family: glyphs.name
        color: "#ffffff"
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
    component Words: Text {
        anchors.left: parent.left
        anchors.right: parent.right
        color: "#ffffff"
        font.family: medium.name
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        maximumLineCount: 1
        textFormat: Text.PlainText
    }
    component Press: Glyph {
        id: press

        property string what

        objectName: what
        width: 92 * face.u
        height: width
        font.pixelSize: 46 * face.u

        MouseArea {
            anchors.fill: parent
            enabled: face.touchEnabled
            onClicked: face.touched(press.what)
        }
    }

    implicitWidth: 410
    implicitHeight: 502
    color: "#000000"
    onContentChanged: {
        if (time.text !== String(content.time || ""))
            minute++;
        time.text = content.time || "";
    }

    FontLoader {
        id: light

        source: "../theme/fonts/Sora-Light.ttf"
    }
    FontLoader {
        id: medium

        source: "../theme/fonts/Sora-Medium.ttf"
    }
    FontLoader {
        id: glyphs

        source: "../ui/fonts/Phosphor-Bold.ttf"
    }

    MouseArea {
        anchors.fill: parent
        enabled: face.touchEnabled
        onClicked: face.touched("tap")
    }

    Item {
        id: middle

        anchors.fill: parent
        anchors.margins: 40 * face.u
        transform: Translate {
            x: (face.drift % 2 ? 4 : -4) * face.u
            y: (face.drift > 1 ? 4 : -4) * face.u
        }

        Item {
            objectName: "clock"
            anchors.fill: parent
            visible: !face.call

            Text {
                id: time

                readonly property real size: (face.bare ? 112 : 78) * face.u

                objectName: "time"
                anchors.left: parent.left
                anchors.right: parent.right
                visible: face.dial === ""
                y: (face.bare ? 88 : 14) * face.u
                height: size * 1.2
                color: "#ffffff"
                font.family: light.name
                font.pixelSize: size
                font.letterSpacing: -0.02 * size
                fontSizeMode: Text.HorizontalFit
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.PlainText
            }
            Words {
                id: date

                objectName: "date"
                y: face.dial === "hands" ? 324 * face.u : face.dial === "stacked" ? 308 * face.u : time.y + time.height
                text: face.content.date || ""
                color: "#b8b8b8"
                font.pixelSize: (face.bare ? 26 : 22) * face.u
            }
            Words {
                objectName: "weather"
                anchors.top: date.bottom
                anchors.topMargin: 6 * face.u
                text: face.content.weather || ""
                visible: face.bare && text !== ""
                color: "#4db4ff"
                font.pixelSize: 22 * face.u
            }

            // Two hands over twelve marks.
            Item {
                id: hands

                objectName: "hands"
                anchors.horizontalCenter: parent.horizontalCenter
                y: 4 * face.u
                width: 304 * face.u
                height: width
                visible: face.dial === "hands"

                Repeater {
                    model: 12

                    Rectangle {
                        required property int index

                        x: hands.width / 2 - width / 2
                        width: (index % 3 ? 3 : 5) * face.u
                        height: (index % 3 ? 12 : 22) * face.u
                        radius: width / 2
                        antialiasing: true
                        color: index % 3 ? "#8c8c8c" : "#ffffff"
                        transform: Rotation {
                            origin.x: width / 2
                            origin.y: hands.height / 2
                            angle: index * 30
                        }
                    }
                }
                Rectangle {
                    objectName: "hourHand"
                    x: (parent.width - width) / 2
                    y: parent.height / 2 - height + width / 2
                    width: 11 * face.u
                    height: 88 * face.u
                    radius: width / 2
                    antialiasing: true
                    transformOrigin: Item.Bottom
                    rotation: face.dial ? (face.content.at[0] % 12) * 30 + face.content.at[1] / 2 : 0
                }
                Rectangle {
                    objectName: "minuteHand"
                    x: (parent.width - width) / 2
                    y: parent.height / 2 - height + width / 2
                    width: 7 * face.u
                    height: 128 * face.u
                    radius: width / 2
                    antialiasing: true
                    color: "#4db4ff"
                    transformOrigin: Item.Bottom
                    rotation: face.dial ? face.content.at[1] * 6 : 0
                }
            }

            // The hour over the minutes.
            Column {
                objectName: "stacked"
                anchors.horizontalCenter: parent.horizontalCenter
                visible: face.dial === "stacked"

                Repeater {
                    // As the clock writes it: "07:05", "7:05 PM".
                    model: (/[0-9]+:[0-9]+/.exec(String(face.content.time || "")) || [":"])[0].split(":")

                    Text {
                        required property string modelData
                        required property int index

                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData
                        height: 146 * face.u
                        verticalAlignment: Text.AlignVCenter
                        color: index ? "#4db4ff" : "#ffffff"
                        font.family: index ? light.name : medium.name
                        font.pixelSize: 158 * face.u
                        textFormat: Text.PlainText
                    }
                }
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                spacing: 4 * face.u
                visible: percent.text !== ""

                Glyph {
                    visible: face.content.charging === true
                    name: "lightning"
                    color: "#5dd879"
                    font.pixelSize: 22 * face.u
                    anchors.verticalCenter: percent.verticalCenter
                }
                Text {
                    id: percent

                    objectName: "battery"
                    text: face.content.percent || ""
                    color: face.content.battery <= 15 && !face.content.charging ? "#ff6b5e" : "#8c8c8c"
                    font.family: medium.name
                    font.pixelSize: 20 * face.u
                }
            }

            Column {
                objectName: "note"
                anchors.top: date.bottom
                anchors.topMargin: 26 * face.u
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 6 * face.u
                visible: face.note !== null

                Words {
                    objectName: "noteApp"
                    text: face.note ? face.note.app + (face.note.more > 0 ? "  +" + face.note.more : "") : ""
                    color: "#4db4ff"
                    font.pixelSize: 21 * face.u
                }
                Words {
                    objectName: "noteTitle"
                    text: face.note ? face.note.title : ""
                    font.pixelSize: 29 * face.u
                    maximumLineCount: noteBody.visible ? 1 : 3
                    wrapMode: Text.Wrap
                }
                Words {
                    id: noteBody

                    objectName: "noteBody"
                    text: face.note ? face.note.body : ""
                    visible: text !== ""
                    color: "#b8b8b8"
                    font.pixelSize: 22 * face.u
                    maximumLineCount: 3
                    wrapMode: Text.Wrap
                }
            }

            Column {
                objectName: "media"
                anchors.top: date.bottom
                anchors.topMargin: 26 * face.u
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 6 * face.u
                visible: face.media !== null

                Words {
                    objectName: "mediaTitle"
                    text: face.media ? face.media.title : ""
                    font.pixelSize: 27 * face.u
                }
                Words {
                    text: face.media ? face.media.artist : ""
                    color: "#b8b8b8"
                    font.pixelSize: 21 * face.u
                }
                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 6 * face.u
                    visible: face.touchEnabled

                    Press {
                        id: previousButton

                        what: "previous"
                        name: "skip-back"
                    }
                    Press {
                        id: playButton

                        what: "playpause"
                        name: face.media && face.media.playing ? "pause" : "play"
                        font.pixelSize: 58 * face.u
                    }
                    Press {
                        id: nextButton

                        what: "next"
                        name: "skip-forward"
                    }
                }
            }
        }

        Column {
            objectName: "call"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 16 * face.u
            visible: face.call !== null

            Glyph {
                anchors.horizontalCenter: parent.horizontalCenter
                name: face.call && face.call.icon || "phone-call"
                color: "#5dd879"
                font.pixelSize: (face.call && face.call.answers ? 58 : 84) * face.u
            }
            Words {
                objectName: "callName"
                text: face.call ? face.call.name : ""
                font.pixelSize: 40 * face.u
                maximumLineCount: face.call && face.call.answers ? 1 : 2
                wrapMode: Text.Wrap
            }
            Words {
                text: face.call ? face.call.line : ""
                color: "#b8b8b8"
                font.pixelSize: 23 * face.u
            }
            Words {
                text: face.call ? face.call.hint : ""
                color: "#8c8c8c"
                font.pixelSize: 19 * face.u
            }
            // Held for a moment, as a pocket or a palm touches them too.
            Row {
                objectName: "answers"
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 70 * face.u
                visible: face.call !== null && face.call.answers === true

                Repeater {
                    id: answers

                    model: [
                        {
                            what: "decline",
                            glyph: "phone-disconnect",
                            fill: "#d60000"
                        },
                        {
                            what: "answer",
                            glyph: "phone",
                            fill: "#00b800"
                        }
                    ]

                    Rectangle {
                        id: held

                        required property var modelData

                        objectName: modelData.what
                        width: 104 * face.u
                        height: width
                        radius: width / 2
                        color: modelData.fill
                        scale: hold.pressed ? 1.15 : 1

                        Behavior on scale {
                            NumberAnimation {
                                duration: hold.pressAndHoldInterval
                            }
                        }

                        Glyph {
                            anchors.centerIn: parent
                            name: held.modelData.glyph
                            font.pixelSize: 50 * face.u
                        }
                        MouseArea {
                            id: hold

                            anchors.fill: parent
                            enabled: face.touchEnabled
                            pressAndHoldInterval: face.holdFor
                            onPressAndHold: face.touched(held.modelData.what)
                        }
                    }
                }
            }
        }
    }
}
