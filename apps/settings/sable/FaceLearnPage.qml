import QtQuick
import QtQuick.Shapes
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import Nemo.KeepAlive 1.2
import "ui"
import "ui/Look.js" as Look

// The phone learns the owner's face: what the camera sees, as in a mirror,
// in a ring that fills, and what to do next.
// Leaving stops it.
SablePage {
    id: page

    property string pin: ""
    // "pin", "fetch", "look", "done" or "failed".
    property string phase: "pin"
    property string wants: ""
    property string failure: ""
    property real filled: 0
    property bool started: false
    readonly property bool looking: phase === "look" && status === PageStatus.Active
    property bool mirrored: false
    readonly property bool seen: looking && mirrored

    readonly property var guidance: ({
            "": qsTr("Look at the phone"),
            "straight": qsTr("Look straight at the phone"),
            "aside": qsTr("Turn your head a little to one side"),
            "other-side": qsTr("Now a little to the other side"),
            "closer": qsTr("Hold the phone closer"),
            "nobody": qsTr("Hold the phone in front of your face"),
            "dark": qsTr("It's too dark. Find some light")
        })
    readonly property string headline: phase === "pin" ? qsTr("Checking…") : phase === "fetch" ? qsTr("Downloading") : phase === "done" ? qsTr("Done") : phase === "failed" ? qsTr("That didn't work") : guidance[wants] || guidance[""]
    readonly property string words: phase === "fetch" ? qsTr("What face unlock needs, once: %1%").arg(Math.round(filled * 100)) : phase === "done" ? qsTr("Wake the phone and look at it to open it.") : phase === "failed" ? failure : ""

    objectName: "faceLearnPage"
    onStatusChanged: {
        if (status === PageStatus.Active && !started) {
            started = true;
            Security.enrollFace(pin);
            pin = "";
        } else if (status === PageStatus.Deactivating && phase !== "done" && phase !== "failed") {
            Security.cancelFaceEnroll();
        }
    }

    Connections {
        target: Security

        function onFaceStatus(word, done, of) {
            page.phase = word === "fetch" ? "fetch" : "look";
            if (word === "fetch" || word === "step") {
                page.filled = done / Math.max(1, of);
                page.wants = "";
                if (word === "step")
                    Haptics.light();
            } else if (word === "look") {
                page.filled = 0;
            } else {
                page.wants = word;
            }
        }
        function onFacePictureChanged() {
            if (page.looking && Security.facePicture !== "")
                mirror.source = Security.facePicture;
            asking.waits = false;
        }
        function onFaceLearnt() {
            page.phase = "done";
            page.filled = 1;
            Haptics.medium();
        }
        function onFaceFailed(reason) {
            page.phase = "failed";
            page.failure = reason;
            Haptics.heavy();
        }
    }

    Timer {
        id: asking

        property bool waits: false

        interval: 100
        repeat: true
        running: page.looking
        onRunningChanged: waits = false
        onTriggered: if (!waits) {
            waits = true;
            Security.loadFacePicture();
        }
    }

    // Nobody touches the screen meanwhile.
    DisplayBlanking {
        preventBlanking: page.status === PageStatus.Active && page.phase !== "done" && page.phase !== "failed"
    }

    TitleBar {
        id: title

        u: page.u
        title: qsTr("Face unlock")
    }

    Column {
        anchors.top: title.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        spacing: 16 * page.u
        topPadding: Math.max(8 * page.u, (height - ring.height - texts.height - spacing) / 2 - 24 * page.u)

        Item {
            id: ring

            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(280 * page.u, page.height * 0.52, page.width * 0.8)
            height: width

            Image {
                id: mirror

                objectName: "faceMirror"
                anchors.fill: parent
                anchors.margins: 12 * page.u
                asynchronous: true
                cache: false
                retainWhileLoading: true
                mirror: true
                fillMode: Image.PreserveAspectCrop
                visible: page.seen
                onStatusChanged: if (status === Image.Ready)
                    page.mirrored = true
            }
            // Leaves a circle of it, on any renderer.
            Shape {
                anchors.fill: mirror
                visible: page.seen
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    strokeWidth: 0
                    strokeColor: "transparent"
                    fillColor: Look.black
                    fillRule: ShapePath.OddEvenFill
                    startX: -1
                    startY: -1

                    PathLine {
                        x: mirror.width + 1
                        y: -1
                    }
                    PathLine {
                        x: mirror.width + 1
                        y: mirror.height + 1
                    }
                    PathLine {
                        x: -1
                        y: mirror.height + 1
                    }
                    PathLine {
                        x: -1
                        y: -1
                    }
                    PathAngleArc {
                        centerX: mirror.width / 2
                        centerY: mirror.height / 2
                        radiusX: mirror.width / 2
                        radiusY: radiusX
                        startAngle: 0
                        sweepAngle: 360
                        moveToStart: true
                    }
                }
            }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                Arc {
                    strokeColor: Look.line
                }
                Arc {
                    strokeColor: page.phase === "failed" ? Look.alert : Look.accent
                    sweep: 360 * page.filled
                }
            }
            SableIcon {
                anchors.centerIn: parent
                visible: !page.seen
                name: page.phase === "done" ? "check" : page.phase === "failed" ? "alert" : page.phase === "fetch" ? "download" : "person"
                size: ring.width * 0.5
                color: page.phase === "failed" ? Look.alert : Look.ink
            }
        }
        Column {
            id: texts

            x: 24 * page.u
            width: parent.width - 2 * x
            spacing: 6 * page.u

            Text {
                objectName: "faceHeadline"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: page.headline
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 22 * page.u
                font.weight: Font.Light
                Accessible.role: Accessible.StaticText
                Accessible.name: text
            }
            Text {
                objectName: "faceWords"
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: page.words
                visible: text !== ""
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 15 * page.u
            }
        }
    }

    component Arc: ShapePath {
        property real sweep: 360

        strokeWidth: 5 * page.u
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
            centerX: ring.width / 2
            centerY: ring.height / 2
            radiusX: ring.width / 2 - 4 * page.u
            radiusY: radiusX
            startAngle: -90
            sweepAngle: sweep
        }
    }
}
