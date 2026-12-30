pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import MarathonApp.Camera 1.0
import Marathon.Platform 1.0 as Platform
import "ui"
import "ui/Look.js" as Look
import "Codes.js" as Codes

// The camera on the square screen: the picture on the left is the viewfinder,
// a strip on the right has the buttons, and the keyboard has everything.
// Lies over CameraControls, which keeps the shutter, the focus and the zoom.
Item {
    id: deck

    // The CameraControls under this.
    required property var controls
    readonly property var view: controls.captureView
    readonly property var camera: controls.camera
    readonly property var controller: camera.controller
    readonly property real u: view.designUnit
    readonly property bool photo: camera.captureMode === Camera.CaptureStillImage
    readonly property bool recording: view.recording
    readonly property bool hasVideoFormats: !photo && controller.backendId === "zinwa-q25"
    readonly property bool hasFlash: CameraConfigs.supportedFlashModes.length > 1
    readonly property bool hasPhotoProcessing: photo && CameraConfigs.photoProcessingSupported
    readonly property bool hasQrScanner: controller.backendId === "zinwa-q25" && photo
    readonly property bool qrMode: controller.qrScanEnabled
    property int qrAction: 0

    // A single explicit action per result. Default selection is always safe.
    readonly property var qrActions: controller.qrText === "" ? [
        {
            name: qsTr("Close"),
            act: closeQr
        }
    ] : (controller.qrKind === "wifi" ? [
            {
                name: qsTr("Scan again"),
                act: rescanQr
            },
            scannedWifi.ssid !== "" ? {
                name: qsTr("Wi-Fi settings"),
                act: joinQr
            } : null].filter(a => a !== null) : [
            {
                name: qsTr("Copy"),
                act: copyQr
            },
            controller.qrKind === "website" ? {
                name: qsTr("Open website"),
                act: openQr
            } : null, scannedUse !== null ? {
                name: controls.offerFor(scannedUse),
                act: useQr
            } : null,
            {
                name: qsTr("Scan again"),
                act: rescanQr
            }
        ].filter(a => a !== null)).concat([
        {
            name: qsTr("Close"),
            act: closeQr
        }
    ])

    onQrModeChanged: qrAction = 0
    onHasQrScannerChanged: {
        if (!hasQrScanner && qrMode)
            closeQr();
    }

    function toggleQr() {
        if (qrMode)
            return closeQr();
        if (!hasQrScanner || !view._canCapture || view.countingDown || recording || view.captureBusy || bracket.length > 0 || _videoAsked)
            return;
        legend = false;
        if (menu.open)
            menu.close();
        _held = 0;
        hold.stop();
        controller.qrScanEnabled = true;
    }

    function closeQr() {
        controller.qrScanEnabled = false;
    }

    function rescanQr() {
        controller.resetQrResult();
        qrAction = 0;
    }

    function copyQr() {
        const copied = controller.copyQrResult();
        closeQr();
        say(copied ? qsTr("QR content copied") : qsTr("Could not copy QR content"));
    }

    function openQr() {
        if (controller.qrKind !== "website")
            return;
        const opened = controller.openQrWebsite();
        closeQr();
        if (!opened)
            say(qsTr("Could not open website"));
    }

    // A number, a contact or a place: what the same code offers unasked.
    readonly property var scannedUse: {
        const code = ["text", "contact"].includes(controller.qrKind) ? Codes.read(controller.qrText) : null;
        return code && code.open && !(code.kind === "link") ? code : null;
    }

    function useQr() {
        const code = scannedUse;
        closeQr();
        if (code)
            controls.useIt(code);
    }

    function joinQr() {
        if (controller.qrKind !== "wifi" || scannedWifi.ssid === "")
            return;
        const code = controller.qrText;
        closeQr();
        Platform.Navigation.launchAppWithRoute("settings", "wifi", JSON.stringify({
            code: code
        }));
    }

    function pressQr(event) {
        if (event.isAutoRepeat)
            return true;
        switch (event.key) {
        case Qt.Key_Q:
        case Qt.Key_Escape:
        case Qt.Key_Back:
            closeQr();
            break;
        case Qt.Key_Up:
        case Qt.Key_Left:
            qrAction = (qrAction + qrActions.length - 1) % qrActions.length;
            break;
        case Qt.Key_Down:
        case Qt.Key_Right:
            qrAction = (qrAction + 1) % qrActions.length;
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            qrActions[Math.min(qrAction, qrActions.length - 1)].act();
            break;
        }
        return true;
    }

    // What just changed, for a moment: a word, or a value among its steps.
    property string message
    property var steps: []
    property int step: -1
    property bool legend: false
    // The exposures still to take of three.
    property var bracket: []
    // Video was asked for while the camera took photos.
    property bool _videoAsked: false
    property int _held: 0
    // What up and down go on with while its steps show.
    property var _adjust: null

    readonly property var help: [[qsTr("Space"), photo ? qsTr("Take the photo") : qsTr("Start or stop")], [qsTr("Enter"), qsTr("The same, or use the QR code")], ["V", qsTr("Video")], ["F", qsTr("Focus")], [qsTr("Hold F"), qsTr("Hold focus")], ["E  D", qsTr("Brighter, darker")], [qsTr("Hold E"), qsTr("Hold exposure")], ["Z  X", qsTr("Zoom in, out")], ["A", qsTr("All automatic")], ["C", qsTr("Other camera")], ["L", qsTr("Flash")], ["T", qsTr("Timer")], ["B", qsTr("Three exposures")], ["R", hasVideoFormats ? qsTr("Video format") : qsTr("Shape")], ["N", qsTr("Lines")], ["G", qsTr("Last picture")], ["H", qsTr("These keys")]].concat(hasPhotoProcessing ? [["P", qsTr("Photo style")], ["K", qsTr("Photo noise reduction")]] : []).concat(hasQrScanner ? [["Q", qsTr("Scan QR code")]] : [["Q", qsTr("Copy the QR code")]])

    function say(text) {
        steps = [];
        message = text;
        fade.restart();
    }

    function showStep(name, values, index) {
        _adjust = null;
        message = name;
        steps = values;
        step = index;
        fade.restart();
    }

    function signed(value) {
        return (value > 0 ? "+" : value < 0 ? "\u2212" : "") + controls.number(Math.abs(value));
    }

    function expose(by) {
        if (!controller.exposureSupported)
            return say(qsTr("This camera sets its exposure itself"));
        const values = [-3, -2.5, -2, -1.5, -1, -0.5, 0, 0.5, 1, 1.5, 2, 2.5, 3];
        const at = Math.max(0, Math.min(values.length - 1, values.indexOf(controls.keptExposure) + by));
        controls.keptExposure = values[at];
        controller.exposureCompensation = values[at];
        showStep(qsTr("Exposure"), values.map(signed), at);
        _adjust = expose;
    }

    function holdExposure() {
        if (!controller.exposureLockSupported)
            return say(qsTr("This camera sets its exposure itself"));
        controller.exposureLocked = !controller.exposureLocked;
        say(controller.exposureLocked ? qsTr("Exposure held") : qsTr("Exposure automatic"));
    }

    function focusMiddle(hold) {
        const frame = controls.frame;
        controls.focusAt(frame.x + frame.width / 2, frame.y + frame.height / 2, hold);
    }

    function zoom(by) {
        const stops = [];
        for (let z = controls._minZoom; z < controls._maxZoom; z += z < 2 ? 0.5 : 1)
            stops.push(Math.round(z * 10) / 10);
        stops.push(controls._maxZoom);
        if (stops.length < 2)
            return say(qsTr("This camera has no zoom"));
        const now = controls.zoomGoal;
        const beyond = stops.filter(z => by > 0 ? z > now + 0.05 : z < now - 0.05);
        const next = beyond.length === 0 ? (by > 0 ? stops.length - 1 : 0) : stops.indexOf(by > 0 ? beyond[0] : beyond[beyond.length - 1]);
        controls.zoomTo(stops[next], true);
        showStep(qsTr("Zoom"), stops.map(controls.multiplier), next);
        _adjust = zoom;
    }

    function automatic() {
        controls.keptExposure = 0;
        controls.resetFocus();
        Settings.mode.timer = 0;
        controls.zoomTo(1, true);
        say(qsTr("All automatic"));
    }

    function nextFlash() {
        const modes = CameraConfigs.supportedFlashModes;
        if (!hasFlash)
            return say(qsTr("This camera has no flash"));
        const next = (modes.indexOf(Settings.mode.flash) + 1) % modes.length;
        Settings.mode.flash = modes[next];
        showStep(qsTr("Flash"), modes.map(flashName), next);
    }

    function flashName(mode) {
        switch (mode) {
        case Camera.FlashAuto:
            return qsTr("Auto");
        case Camera.FlashOff:
            return qsTr("Off");
        default:
            return qsTr("On");
        }
    }

    function nextTimer() {
        const delays = [0, 3, 10];
        const next = (delays.indexOf(Settings.mode.timer) + 1) % delays.length;
        Settings.mode.timer = delays[next];
        showStep(qsTr("Timer"), [qsTr("Off"), qsTr("3 s"), qsTr("10 s")], next);
    }

    function videoFormatName() {
        switch (Settings.q25VideoFormat) {
        case CameraConfigs.VideoFormatLandscape:
            return qsTr("Landscape (16:9)");
        case CameraConfigs.VideoFormatPortrait:
            return qsTr("Portrait (9:16)");
        default:
            return qsTr("Auto");
        }
    }

    function nextShape() {
        if (!photo) {
            if (!hasVideoFormats)
                return say(qsTr("Video has the camera's own shape"));
            if (view.videoFormatLocked)
                return;
            Settings.global.q25VideoFormat = (Settings.q25VideoFormat + 1) % 3;
            say(videoFormatName());
            return;
        }
        const square = Settings.aspectRatio === CameraConfigs.AspectRatio_1_1;
        Settings.mode.aspectRatio = square ? CameraConfigs.AspectRatio_4_3 : CameraConfigs.AspectRatio_1_1;
        showStep(qsTr("Shape"), ["1:1", "4:3"], square ? 1 : 0);
    }

    function nextPhotoStyle() {
        if (!hasPhotoProcessing)
            return;
        Settings.global.q25PhotoStyle = Settings.global.q25PhotoStyle === 1 ? 0 : 1;
        say(Settings.global.q25PhotoStyle === 1 ? qsTr("Vivid photo") : qsTr("Natural photo"));
    }

    function toggleNoiseReduction() {
        if (!hasPhotoProcessing)
            return;
        Settings.global.q25NoiseReduction = !Settings.global.q25NoiseReduction;
        say(Settings.global.q25NoiseReduction ? qsTr("Photo noise reduction on") : qsTr("Photo noise reduction off"));
    }

    function toggleLines() {
        const shown = Settings.global.viewfinderGrid !== "none";
        Settings.global.viewfinderGrid = shown ? "none" : "thirds";
        say(shown ? qsTr("Lines off") : qsTr("Lines on"));
    }

    function switchCamera() {
        if (camera.hasCameraOnBothSides)
            controls.flipCamera();
        else
            say(qsTr("This phone has one camera"));
    }

    // Straight to a video, or its end.
    function video() {
        if (recording || !photo)
            return view._triggerCapture();
        _videoAsked = true;
        controls.setMode("video");
    }

    // The same picture darker, as it is and brighter.
    function threeExposures() {
        if (!photo)
            return say(qsTr("Three exposures are for photos"));
        if (!controller.exposureSupported)
            return say(qsTr("This camera sets its exposure itself"));
        if (bracket.length > 0 || !view._canCapture)
            return;
        bracket = [-1, 0, 1];
        nextOfThree();
    }

    function nextOfThree() {
        const taken = 4 - bracket.length;
        if (bracket.length === 0) {
            controller.exposureCompensation = controls.keptExposure;
            return say(qsTr("Three exposures saved"));
        }
        controller.exposureCompensation = controls.keptExposure + bracket[0];
        say(qsTr("Hold still: %1 of 3").arg(taken));
        settle.restart();
    }

    function openMenu() {
        menu.show(qsTr("Camera"), [photo ? {
                icon: "video",
                name: qsTr("Video"),
                key: "V",
                act: () => controls.setMode("video")
            } : {
                icon: "photo",
                name: qsTr("Photo"),
                key: "M",
                act: () => controls.setMode("image")
            }, hasFlash ? {
                icon: "flash",
                name: qsTr("Flash: %1").arg(flashName(Settings.mode.flash)),
                key: "L",
                act: nextFlash
            } : null,
            {
                icon: "stopwatch",
                name: Settings.mode.timer > 0 ? qsTr("Timer: %1 s").arg(Settings.mode.timer) : qsTr("Timer: off"),
                key: "T",
                act: nextTimer
            },
            photo ? {
                icon: "shots",
                name: qsTr("Three exposures"),
                key: "B",
                act: threeExposures
            } : null, photo ? {
                icon: "frame",
                name: qsTr("Shape: %1").arg(Settings.aspectRatio === CameraConfigs.AspectRatio_1_1 ? "1:1" : "4:3"),
                key: "R",
                act: nextShape
            } : hasVideoFormats ? {
                icon: "frame",
                name: qsTr("Video format: %1").arg(videoFormatName()),
                key: "R",
                act: nextShape
            } : null, hasPhotoProcessing ? {
                icon: "photo",
                name: Settings.global.q25PhotoStyle === 1 ? qsTr("Photo style: Vivid") : qsTr("Photo style: Natural"),
                key: "P",
                act: nextPhotoStyle
            } : null, hasPhotoProcessing ? {
                icon: "photo",
                name: Settings.global.q25NoiseReduction ? qsTr("Photo denoise: on") : qsTr("Photo denoise: off"),
                key: "K",
                act: toggleNoiseReduction
            } : null, hasQrScanner ? {
                icon: "photo",
                name: qsTr("Scan QR code"),
                key: "Q",
                act: toggleQr
            } : null,
            {
                icon: "grid",
                name: qsTr("Lines"),
                key: "N",
                act: toggleLines
            },
            {
                icon: "refresh",
                name: qsTr("All automatic"),
                key: "A",
                act: automatic
            },
            {
                icon: "keyboard",
                name: qsTr("Keys"),
                key: "H",
                act: () => legend = true
            }
        ]);
    }

    // Closes what lies over the picture; true if something did.
    function back() {
        if (qrMode) {
            closeQr();
            return true;
        }
        const open = legend || menu.open;
        legend = false;
        if (menu.open)
            menu.close();
        return open;
    }

    // What the QR code in view is for, else the shutter.
    function enter() {
        if (controls.codeOffer !== "")
            controls.useCode();
        else
            view._triggerCapture();
    }

    // A key of the camera; true when it was one.
    function press(event) {
        if (qrMode)
            return pressQr(event);
        const key = event.key;
        if (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))
            return false;
        if (legend && !event.isAutoRepeat) {
            legend = false;
            if (key === Qt.Key_H)
                return true;
        }
        switch (key) {
        case Qt.Key_Z:
            zoom(1);
            return true;
        case Qt.Key_X:
            zoom(-1);
            return true;
        // The trackpad, too: a brush of it does nothing by itself.
        case Qt.Key_Up:
        case Qt.Key_Down:
            if (steps.length > 0 && _adjust)
                _adjust(key === Qt.Key_Up ? 1 : -1);
            return true;
        case Qt.Key_Left:
        case Qt.Key_Right:
            return true;
        case Qt.Key_D:
            expose(-1);
            return true;
        case Qt.Key_F:
        case Qt.Key_E:
            if (!event.isAutoRepeat) {
                _held = key;
                hold.restart();
            }
            return true;
        }
        const once = {
            [Qt.Key_Space]: () => view._triggerCapture(),
            [Qt.Key_Return]: enter,
            [Qt.Key_Enter]: enter,
            [Qt.Key_Select]: enter,
            [Qt.Key_V]: video,
            [Qt.Key_H]: () => legend = true
        };
        // Not while a video records.
        const idle = {
            [Qt.Key_M]: () => controls.setMode(photo ? "video" : "image"),
            [Qt.Key_C]: switchCamera,
            [Qt.Key_L]: nextFlash,
            [Qt.Key_T]: nextTimer,
            [Qt.Key_B]: threeExposures,
            [Qt.Key_R]: nextShape,
            [Qt.Key_N]: toggleLines,
            [Qt.Key_A]: automatic,
            [Qt.Key_G]: () => view.galleryRequested(),
            [Qt.Key_Q]: () => controls.copyCode(),
            [Qt.Key_Menu]: openMenu
        };
        if (hasQrScanner)
            idle[Qt.Key_Q] = toggleQr;
        if (hasPhotoProcessing) {
            idle[Qt.Key_P] = nextPhotoStyle;
            idle[Qt.Key_K] = toggleNoiseReduction;
        }
        const act = once[key] || idle[key];
        if (!act)
            return false;
        if (!event.isAutoRepeat && (once[key] || !recording) && !view.captureBusy && bracket.length === 0)
            act();
        return true;
    }

    // F and E do one thing pressed and another held.
    function release(event) {
        if (qrMode) {
            _held = 0;
            hold.stop();
            return true;
        }
        if (event.isAutoRepeat || event.key !== _held)
            return false;
        _held = 0;
        if (hold.running) {
            hold.stop();
            if (event.key === Qt.Key_F)
                focusMiddle(false);
            else
                expose(1);
        }
        return true;
    }

    Timer {
        id: hold

        interval: 450
        onTriggered: deck._held === Qt.Key_F ? deck.focusMiddle(true) : deck.holdExposure()
    }
    Timer {
        id: fade

        interval: 2500
        onTriggered: {
            deck.message = "";
            deck.steps = [];
        }
    }
    // The camera takes a moment to follow a new exposure.
    Timer {
        id: settle

        interval: 700
        onTriggered: deck.camera.captureImage()
    }
    Timer {
        interval: 400
        running: deck._videoAsked && !deck.photo && deck.view._canCapture
        onTriggered: {
            deck._videoAsked = false;
            deck.view._triggerCapture();
        }
    }
    Connections {
        target: deck.camera.imageCapture
        function onImageSaved() {
            if (deck.bracket.length > 0) {
                deck.bracket = deck.bracket.slice(1);
                // After the capture's own end.
                Qt.callLater(deck.nextOfThree);
            }
        }
        function onCaptureFailed() {
            deck.bracket = [];
            deck.controller.exposureCompensation = deck.controls.keptExposure;
        }
    }

    component RailButton: MouseArea {
        id: button

        property string icon
        property string name
        property bool lit: false

        x: deck.width - deck.view.railWidth / 2 - width / 2
        width: 60 * deck.u
        height: 44 * deck.u
        visible: opacity > 0
        opacity: deck.controls._idleOpacity
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.onPressAction: clicked(null)

        SableIcon {
            anchors.centerIn: parent
            name: button.icon
            size: 26 * deck.u
            color: button.pressed || button.lit ? Look.accent : Look.ink
        }
    }

    RailButton {
        objectName: "railFlash"
        y: deck.controls.railY(0) - height / 2
        icon: Settings.mode.flash === Camera.FlashOff ? "flash-off" : "flash"
        name: qsTr("Flash")
        lit: Settings.mode.flash === Camera.FlashOn || Settings.mode.flash === Camera.FlashTorch
        visible: deck.hasFlash && opacity > 0
        onClicked: deck.nextFlash()
    }
    RailButton {
        objectName: "railMore"
        y: deck.controls.railY(4) - height / 2
        icon: "menu"
        name: qsTr("More")
        onClicked: deck.openMenu()
    }

    MouseArea {
        id: videoFormatButton
        objectName: "videoFormatSelector"
        x: Math.max(12 * deck.u, deck.controls.frame.x + 12 * deck.u)
        y: Math.max(12 * deck.u, deck.controls.frame.y + 12 * deck.u)
        width: formatText.implicitWidth + 20 * deck.u
        height: Math.max(32 * deck.u, formatText.implicitHeight + 8 * deck.u)
        visible: deck.hasVideoFormats && !deck.view.videoFormatLocked && !deck.legend && opacity > 0
        enabled: visible
        opacity: deck.controls._idleOpacity
        Accessible.role: Accessible.Button
        Accessible.name: qsTr("Video format: %1").arg(deck.videoFormatName())
        Accessible.onPressAction: deck.nextShape()
        onClicked: deck.nextShape()

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.7)
            radius: 4 * deck.u
        }
        Text {
            id: formatText
            anchors.centerIn: parent
            text: deck.videoFormatName()
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 14 * deck.u
        }
    }

    // What just changed, or how to take a picture.
    Rectangle {
        objectName: "deckNote"
        x: 12 * deck.u
        y: Math.min(deck.height, deck.controls.frame.y + deck.controls.frame.height) - height - 12 * deck.u
        width: note.width + 20 * deck.u
        height: note.height + 8 * deck.u
        color: Qt.rgba(0, 0, 0, 0.6)
        visible: !deck.legend && !deck.recording && !deck.view.countingDown

        Column {
            id: note

            readonly property real room: deck.width - deck.view.railWidth - 44 * deck.u

            x: 10 * deck.u
            y: 4 * deck.u
            spacing: 2 * deck.u

            Text {
                objectName: "deckMessage"
                width: Math.min(implicitWidth, note.room)
                text: deck.message !== "" ? deck.message : deck.controls.codeOffer !== "" ? qsTr("Trackpad click uses the code, Space takes the photo") : deck.photo ? qsTr("Trackpad click takes the photo") : qsTr("Trackpad click starts the video")
                elide: Text.ElideRight
                color: deck.steps.length > 0 ? Look.muted : Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 13 * deck.u
            }
            // Seven steps at the most, the one set in the middle.
            Row {
                objectName: "deckSteps"
                spacing: 14 * deck.u
                visible: deck.steps.length > 0

                Repeater {
                    readonly property int from: Math.max(0, Math.min(deck.step - 3, deck.steps.length - 7))

                    model: deck.steps.slice(from, from + 7).map((text, i) => ({
                                text: text,
                                on: from + i === deck.step
                            }))

                    Text {
                        required property var modelData

                        text: modelData.text
                        color: modelData.on ? Look.accent : Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 17 * deck.u
                        font.weight: modelData.on ? Font.DemiBold : Font.Normal
                    }
                }
            }
        }
    }

    // The keys, over the picture.
    Rectangle {
        objectName: "deckLegend"
        width: parent.width
        height: parent.height
        color: Qt.rgba(0, 0, 0, 0.88)
        visible: deck.legend

        MouseArea {
            anchors.fill: parent
            onClicked: deck.legend = false
        }
        Text {
            id: legendTitle

            x: 16 * deck.u
            y: 10 * deck.u
            text: qsTr("Camera keys")
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 21 * deck.u
        }
        Grid {
            anchors.top: legendTitle.bottom
            anchors.topMargin: 8 * deck.u
            x: 16 * deck.u
            columns: 2
            flow: Grid.TopToBottom
            rows: Math.ceil(deck.help.length / 2)

            Repeater {
                model: deck.help

                Item {
                    id: line

                    required property var modelData

                    width: (deck.width - 32 * deck.u) / 2
                    height: Math.min(36 * deck.u, (deck.height - 56 * deck.u) / Math.ceil(deck.help.length / 2))

                    Text {
                        width: 58 * deck.u
                        anchors.verticalCenter: parent.verticalCenter
                        text: line.modelData[0]
                        color: Look.accent
                        font.family: Theme.fontFamily
                        font.pixelSize: 15 * deck.u
                        font.weight: Font.DemiBold
                    }
                    Text {
                        x: 60 * deck.u
                        width: parent.width - x
                        anchors.verticalCenter: parent.verticalCenter
                        text: line.modelData[1]
                        elide: Text.ElideRight
                        color: Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 15 * deck.u
                    }
                }
            }
        }
    }

    Rectangle {
        id: scanPanel
        objectName: "qrScanner"
        anchors.fill: parent
        z: 10
        visible: deck.qrMode
        color: Qt.rgba(0, 0, 0, deck.controller.qrText === "" ? 0.16 : 0.88)

        // Block focus, shutter, mode switches and gallery gestures beneath the scanner.
        MouseArea {
            anchors.fill: parent
            preventStealing: true
        }

        Connections {
            target: deck.controller
            function onQrResultChanged() {
                deck.qrAction = 0;
                resultScroll.contentY = 0;
            }
        }

        Platform.WifiCode {
            id: scannedWifi
            text: deck.controller.qrKind === "wifi" ? deck.controller.qrText : ""
        }

        Text {
            id: scanTitle
            anchors.top: parent.top
            anchors.topMargin: 12 * deck.u
            anchors.horizontalCenter: parent.horizontalCenter
            text: deck.controller.qrText === "" ? qsTr("Scan QR code") : deck.controller.qrKind === "wifi" ? qsTr("Wi-Fi network") : deck.controller.qrKind === "website" ? qsTr("Website") : deck.controller.qrKind === "contact" ? qsTr("Contact card") : qsTr("Text")
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 24 * deck.u
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width, parent.height) * 0.56
            height: width
            visible: deck.controller.qrText === ""
            color: "transparent"
            border.color: Look.accent
            border.width: 2 * deck.u
        }

        Flickable {
            id: resultScroll
            objectName: "qrResultScroll"
            anchors.top: scanTitle.bottom
            anchors.topMargin: 12 * deck.u
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 20 * deck.u
            anchors.rightMargin: 20 * deck.u
            height: Math.min(parent.height * 0.4, contentHeight + 8 * deck.u)
            visible: deck.controller.qrText !== ""
            contentWidth: width
            contentHeight: resultText.implicitHeight
            clip: true

            Text {
                id: resultText
                objectName: "qrResultText"
                width: resultScroll.width
                text: deck.controller.qrKind === "wifi" ? (scannedWifi.ssid === "" ? qsTr("Wi-Fi code") : scannedWifi.ssid) : deck.controller.qrText
                textFormat: Text.PlainText
                wrapMode: Text.WrapAnywhere
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 18 * deck.u
            }
        }

        Column {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12 * deck.u
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 40 * deck.u
            spacing: 4 * deck.u

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: deck.controller.qrText === "" ? qsTr("Centre a QR code in the frame") : qsTr("Use arrows and Enter to choose")
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 15 * deck.u
            }

            Repeater {
                model: deck.qrActions
                delegate: Rectangle {
                    id: qrButton
                    required property int index
                    required property var modelData
                    objectName: "qrAction" + index
                    width: parent.width
                    height: 36 * deck.u
                    radius: 4 * deck.u
                    color: index === deck.qrAction ? Look.accent : Qt.rgba(0, 0, 0, 0.85)
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name
                    Accessible.onPressAction: qrButton.modelData.act()

                    Text {
                        anchors.centerIn: parent
                        text: qrButton.modelData.name
                        color: qrButton.index === deck.qrAction ? "black" : Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 17 * deck.u
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            deck.qrAction = qrButton.index;
                            qrButton.modelData.act();
                        }
                    }
                }
            }
        }
    }

    SideMenu {
        id: menu

        objectName: "deckMenu"
        u: deck.u
    }
}
