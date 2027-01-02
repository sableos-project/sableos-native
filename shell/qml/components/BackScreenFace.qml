pragma ComponentBehavior: Bound
import QtQuick
import "../ui/PhosphorGlyphs.js" as Phosphor

// What the small screen on a phone's back shows, drawn by a process of its own
// (shell/src/services/backscreen.cpp) from what BackScreenKeeper.qml says: the
// time, with a notification or the music under it, or who calls. Black where
// it can be: the pixels there are off. The words come translated.
Rectangle {
    id: face

    // time, date, battery, percent, charging; and one or none of
    // call {name, line, hint}, note {app, title, body, more}, media {title, artist, playing}.
    // Not an Item's own `state`, which is a string.
    property var content: ({})
    readonly property var call: content.call || null
    readonly property var note: call ? null : content.note || null
    readonly property var media: call || note ? null : content.media || null
    readonly property bool bare: !note && !media
    readonly property bool touchEnabled: content.touchEnabled === true
    // Its glass is 410 x 502 with round corners of about a fifth of that.
    readonly property real u: width / 410
    // The picture moves a little with each minute, so none of it burns in.
    property int minute: 0
    readonly property int drift: minute % 4

    signal touched(string what)

    // This is invoked only by the rear renderer's dedicated raw reader.
    // Coordinates are panel-normalized; dispatch actions locally, never
    // synthesize global mouse, touchscreen, keyboard or Wayland events.
    function tapAt(nx, ny) {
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
                anchors.top: time.bottom
                text: face.content.date || ""
                color: "#b8b8b8"
                font.pixelSize: (face.bare ? 26 : 22) * face.u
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
                name: "phone-call"
                color: "#5dd879"
                font.pixelSize: 84 * face.u
            }
            Words {
                objectName: "callName"
                text: face.call ? face.call.name : ""
                font.pixelSize: 40 * face.u
                maximumLineCount: 2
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
        }
    }
}
