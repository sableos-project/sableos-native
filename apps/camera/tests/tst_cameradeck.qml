import QtQuick
import QtTest
import Sailfish.Silica 1.0
import Marathon.Platform 1.0 as Platform
import MarathonApp.Camera 1.0

// SableOS's camera on the Q25: the strip of buttons and the keys.
TestCase {
    id: testCase

    name: "CameraDeck"
    when: windowShown
    visible: true
    width: 720
    height: 650

    property var app
    property var overlay
    property var deck
    // A folder for pictures; none unless asked for.
    property string shots

    Component {
        id: appComponent
        CameraApp {}
    }

    function init() {
        Settings.global.backCameraLabels = [];
        Settings.global.position = Camera.BackFace;
        Settings.global.deviceId = "back";
        Settings.global.captureMode = "image";
        Settings.global.viewfinderGrid = "none";
        Settings.global.q25PhotoStyle = 0;
        Settings.global.q25VideoFormat = CameraConfigs.VideoFormatLandscape;
        Settings.global.q25NoiseReduction = false;
        Settings.mode.timer = 0;
        Settings.mode.aspectRatio = -1;
        Settings.deviceId = Qt.binding(() => Settings.global.deviceId);
        app = createTemporaryObject(appComponent, testCase, {
            width: 720,
            height: 650
        });
        tryVerify(() => app.cameraPage && app.cameraPage.captureView.captureOverlay, 5000);
        overlay = app.cameraPage.captureView.captureOverlay;
        tryVerify(() => app.camera.controller.active && overlay.opacity === 1, 5000);
        deck = overlay.deck;
        verify(deck);
        tryVerify(() => findChild(app, "shutter").enabled);
        app.cameraPage.forceActiveFocus();
    }

    function shot(name) {
        if (shots === "")
            return;
        wait(100);
        grabImage(app).save(shots + "/camera-" + name + ".png");
    }

    function photos() {
        return app.camera.controller.photos.length;
    }

    function test_theStripIsBesideThePicture() {
        const frame = app.cameraPage.captureView.frameRect;
        let y = 0;
        for (const name of ["cameraSwitch", "shutter", "cameraRoll", "railMore"]) {
            const item = findChild(app, name);
            verify(item.visible, name);
            const p = item.mapToItem(overlay, 0, 0);
            verify(p.x >= frame.x + frame.width, name + " is beside the picture");
            verify(p.x + item.width <= overlay.width, name + " is on the screen");
            verify(p.y >= y, name + " has its own place");
            y = p.y + item.height;
        }
        verify(y <= overlay.height);
        verify(!findChild(app, "timerToggle").visible);
        verify(!findChild(app, "imageMode").visible);
        compare(findChild(app, "deckMessage").text, "Trackpad click takes the photo");
        shot("deck");
    }

    function test_theTrackpadAndSpaceTakePhotos() {
        for (const key of [Qt.Key_Return, Qt.Key_Space]) {
            const before = photos();
            keyClick(key);
            tryVerify(() => photos() === before + 1);
            tryVerify(() => !app.cameraPage.captureView.captureBusy);
        }
    }

    // Enter uses the code in view; Space still takes the photo.
    function test_qrCodes_data() {
        const people = ["phone", "/contact/save"];
        return [
            {
                tag: "link",
                code: "https://www.Shop.example:443/a?b@c",
                offer: "Open shop.example",
                link: true
            },
            {
                tag: "number",
                code: "tel:+1%20(212)%20555-0100",
                offer: "Call +12125550100",
                go: ["phone", "/call",
                    {
                        number: "+12125550100"
                    }
                ]
            },
            {
                tag: "sms",
                code: "SMSTO:+15550100:See you: at 6",
                offer: "Message +15550100",
                go: ["messages", "conversation",
                    {
                        number: "+15550100",
                        body: "See you: at 6"
                    }
                ]
            },
            {
                tag: "sms link",
                code: "sms:5550100?body=Hi%20there",
                offer: "Message 5550100",
                go: ["messages", "conversation",
                    {
                        number: "5550100",
                        body: "Hi there"
                    }
                ]
            },
            {
                tag: "mail",
                code: "mailto:ann@example.org?subject=x",
                offer: "Mail ann@example.org",
                link: true
            },
            {
                tag: "vcard",
                code: "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Lee;Ann;;;\r\nitem1.TEL;TYPE=CELL:+1 555 0100\r\nEMAIL:ann@example.org\r\nEND:VCARD",
                offer: "Save contact Ann Lee",
                go: people.concat([
                    {
                        name: "Ann Lee",
                        number: "+15550100",
                        email: "ann@example.org"
                    }
                ])
            },
            {
                tag: "mecard",
                code: "MECARD:N:Lee,Ann;TEL:5550100;;",
                offer: "Save contact Ann Lee",
                go: people.concat([
                    {
                        name: "Ann Lee",
                        number: "5550100",
                        email: ""
                    }
                ])
            },
            {
                tag: "place",
                code: "geo:51.5,-0.1",
                offer: "Show on the map",
                link: true
            },
            {
                tag: "text",
                code: "Shelf 12\u202e",
                offer: "Copy “Shelf 12”"
            },
            {
                tag: "script",
                code: "javascript:alert(1)",
                offer: "Copy “javascript:alert(1)”"
            },
            {
                tag: "a name before the site",
                code: "https://bank.example@evil.example/",
                offer: "Copy “https://bank.example@evil.example/”"
            },
            {
                tag: "look-alike letters",
                code: "https://b\u0430nk.example/",
                offer: "Copy “https://b\u0430nk.example/”"
            }
        ];
    }

    function test_qrCodes(data) {
        const links = [];
        overlay.openLink = url => links.push(url);
        Platform.Navigation.reset();
        Clipboard.text = "";
        app.camera.controller.code = data.code;
        compare(overlay.codeOffer, data.offer);
        compare(links.length + Platform.Navigation.launched.length, 0, "nothing opens by itself");
        const before = photos();
        keyClick(Qt.Key_Return);
        compare(links, data.link ? [data.code] : []);
        compare(Platform.Navigation.launched, data.go ? [data.go.slice(0, 2).concat([JSON.stringify(data.go[2])])] : []);
        compare(Clipboard.text, data.link || data.go ? "" : data.code);
        keyClick(Qt.Key_Q);
        compare(Clipboard.text, data.code);
        compare(photos(), before);
        shot("code-" + data.tag);
        keyClick(Qt.Key_Space);
        tryVerify(() => photos() === before + 1);
        tryVerify(() => !app.cameraPage.captureView.captureBusy);
        app.camera.controller.code = "";
        compare(overlay.codeOffer, "");
        keyClick(Qt.Key_Return);
        tryVerify(() => photos() === before + 2);
    }

    function test_vRecordsAndStops() {
        keyClick(Qt.Key_V);
        tryVerify(() => app.camera.controller.isRecording, 3000);
        verify(!findChild(app, "railMore").visible || findChild(app, "railMore").opacity < 1);
        const zoom = overlay.zoom;
        keyClick(Qt.Key_Z);
        tryVerify(() => overlay.zoom > zoom);
        keyClick(Qt.Key_M);
        compare(app.mode, "video", "the mode stays while it records");
        keyClick(Qt.Key_V);
        tryVerify(() => !app.camera.controller.isRecording);
        keyClick(Qt.Key_M);
        compare(app.mode, "photo");
    }

    function test_exposureStepsHoldsAndResets() {
        const controller = app.camera.controller;
        keyClick(Qt.Key_E);
        compare(controller.exposureCompensation, 0.5);
        shot("exposure");
        keyClick(Qt.Key_D);
        keyClick(Qt.Key_D);
        compare(controller.exposureCompensation, -0.5);
        keyClick(Qt.Key_F);
        compare(controller.exposureCompensation, -0.5, "a new focus point keeps it");
        verify(overlay._ringShown);
        keyPress(Qt.Key_E);
        tryVerify(() => controller.exposureLocked);
        keyRelease(Qt.Key_E);
        compare(controller.exposureCompensation, -0.5, "held is not pressed");
        keyPress(Qt.Key_F);
        tryVerify(() => overlay.locked);
        keyRelease(Qt.Key_F);
        keyClick(Qt.Key_A);
        verify(!overlay.locked && !controller.exposureLocked);
        compare(controller.exposureCompensation, 0);
    }

    function test_threeExposures() {
        const before = photos();
        keyClick(Qt.Key_B);
        compare(app.camera.controller.exposureCompensation, -1);
        tryVerify(() => photos() === before + 3, 6000);
        tryCompare(app.camera.controller, "exposureCompensation", 0);
        compare(deck.bracket.length, 0);
    }

    function test_zoomStops() {
        keyClick(Qt.Key_Up);
        compare(overlay.zoomGoal, 1, "a brush of the trackpad does nothing");
        keyClick(Qt.Key_Z);
        tryCompare(overlay, "zoom", 1.5);
        keyClick(Qt.Key_Up);
        tryCompare(overlay, "zoom", 2);
        shot("zoom");
        keyClick(Qt.Key_X);
        keyClick(Qt.Key_X);
        tryCompare(overlay, "zoom", 1);
        keyClick(Qt.Key_X);
        compare(overlay.zoom, 1);
    }

    function test_theOtherSettings() {
        keyClick(Qt.Key_T);
        compare(Settings.mode.timer, 3);
        keyClick(Qt.Key_N);
        compare(Settings.global.viewfinderGrid, "thirds");
        const ratio = Settings.aspectRatio;
        keyClick(Qt.Key_R);
        verify(Settings.aspectRatio !== ratio);
        shot("43");
        keyClick(Qt.Key_L);
        compare(deck.message, "This camera has no flash");
        keyClick(Qt.Key_C);
        compare(Settings.deviceId, "front");
    }

    function test_menuAndKeys() {
        mouseClick(findChild(app, "railMore"));
        const menu = findChild(app, "deckMenu");
        verify(menu.open);
        shot("menu");
        verify(app.handleBack());
        verify(!menu.open);
        keyClick(Qt.Key_H);
        verify(deck.legend);
        shot("keys");
        keyClick(Qt.Key_H);
        verify(!deck.legend);
        keyClick(Qt.Key_H);
        const before = photos();
        keyClick(Qt.Key_Space);
        verify(!deck.legend, "any key closes the list");
        tryVerify(() => photos() === before + 1, 5000, "and still does its own");
    }

    function test_q25VideoFormatAndDeviceIsolation() {
        const controller = app.camera.controller;
        controller.backendId = "zinwa-q25";
        keyClick(Qt.Key_M);
        tryCompare(app, "mode", "video");
        const view = app.cameraPage.captureView;
        const selector = findChild(app, "videoFormatSelector");
        tryVerify(() => selector.visible);
        compare(Settings.q25VideoFormat, CameraConfigs.VideoFormatLandscape);
        const sideways = overlay.pictureRotation % 180 !== 0;
        fuzzyCompare(view.frameRect.height / view.frameRect.width, sideways ? 16 / 9 : 9 / 16, 0.01);
        mouseClick(selector);
        compare(Settings.q25VideoFormat, CameraConfigs.VideoFormatPortrait);
        fuzzyCompare(view.frameRect.height / view.frameRect.width, sideways ? 9 / 16 : 16 / 9, 0.01);
        app.cameraPage.forceActiveFocus();
        keyClick(Qt.Key_R);
        compare(Settings.q25VideoFormat, CameraConfigs.VideoFormatAuto);
        keyClick(Qt.Key_R);
        compare(Settings.q25VideoFormat, CameraConfigs.VideoFormatLandscape);
        keyClick(Qt.Key_V);
        tryVerify(() => controller.isRecording);
        compare(controller.lastVideoFormat, CameraConfigs.VideoFormatLandscape);
        verify(!selector.visible);
        keyClick(Qt.Key_R);
        compare(Settings.q25VideoFormat, CameraConfigs.VideoFormatLandscape);
        keyClick(Qt.Key_V);
        tryVerify(() => !controller.isRecording);
        tryVerify(() => selector.visible);
        controller.backendId = "unihertz-titan2";
        verify(!selector.visible);
        compare(view.videoFormat, CameraConfigs.VideoFormatAuto);
        keyClick(Qt.Key_R);
        compare(Settings.q25VideoFormat, CameraConfigs.VideoFormatLandscape);
        keyClick(Qt.Key_M);
        tryCompare(app, "mode", "photo");
        controller.backendId = "zinwa-q25";
        keyClick(Qt.Key_M);
        tryCompare(app, "mode", "video");
        compare(view.videoFormat, CameraConfigs.VideoFormatLandscape);
    }

    function test_q25PhotoProfilesAndDeviceIsolation() {
        const controller = app.camera.controller;
        verify(!deck.hasPhotoProcessing);
        controller.backendId = "zinwa-q25";
        tryVerify(() => deck.hasPhotoProcessing);
        Settings.mode.aspectRatio = -1;
        compare(Settings.aspectRatio, CameraConfigs.AspectRatio_4_3);
        keyClick(Qt.Key_P);
        compare(controller.photoStyle, 1);
        keyClick(Qt.Key_K);
        verify(controller.noiseReduction);
        keyClick(Qt.Key_R);
        compare(Settings.aspectRatio, CameraConfigs.AspectRatio_1_1);
        // User's crop selection remains intact when switching devices.
        controller.backendId = "unihertz-titan2";
        verify(!deck.hasPhotoProcessing);
        compare(Settings.aspectRatio, CameraConfigs.AspectRatio_1_1);
        keyClick(Qt.Key_P);
        compare(Settings.global.q25PhotoStyle, 1);
        keyClick(Qt.Key_K);
        verify(Settings.global.q25NoiseReduction);
    }

    function test_q25QrScannerExplicitActions() {
        const controller = app.camera.controller;
        keyClick(Qt.Key_Q);
        verify(!deck.qrMode, "not enabled on another backend");
        controller.backendId = "zinwa-q25";
        const before = photos();
        keyClick(Qt.Key_Q);
        verify(deck.qrMode);
        verify(findChild(app, "qrScanner").visible);
        keyClick(Qt.Key_Space);
        compare(photos(), before);
        controller.qrKind = "website";
        controller.qrText = "https://example.org";
        compare(controller.qrOpens, 0, "detection never opens a URL");
        compare(controller.qrCopies, 0);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(controller.qrOpens, 1);
        verify(!deck.qrMode);
        keyClick(Qt.Key_Q);
        controller.qrKind = "text";
        controller.qrText = "javascript:alert(1)";
        compare(deck.qrActions.length, 3, "untrusted scheme is only copyable");
        keyClick(Qt.Key_Return);
        compare(controller.qrCopies, 1);
        compare(controller.qrOpens, 1);
        compare(photos(), before);
    }

    // The scanner offers a number or a contact what the picture's offer does.
    function test_q25QrScannerUsesANumber() {
        const controller = app.camera.controller;
        controller.backendId = "zinwa-q25";
        Platform.Navigation.reset();
        keyClick(Qt.Key_Q);
        controller.qrKind = "text";
        controller.qrText = "tel:5550100";
        controller.code = "tel:5550100";
        compare(overlay.codeOffer, "", "one offer at a time");
        compare(deck.qrActions.map(a => a.name), ["Copy", "Call 5550100", "Scan again", "Close"]);
        compare(Platform.Navigation.launched, []);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(Platform.Navigation.launched[0].slice(0, 2), ["phone", "/call"]);
        verify(!deck.qrMode);
    }

    function test_aWifiCodeIsNotCopied() {
        Clipboard.text = "";
        app.camera.controller.code = "WIFI:T:WPA;S:Home;P:secret;;";
        keyClick(Qt.Key_Q);
        compare(Clipboard.text, "");
    }

    function test_q25QrWifiRescanAndBack() {
        const controller = app.camera.controller;
        controller.backendId = "zinwa-q25";
        keyClick(Qt.Key_Q);
        controller.qrKind = "wifi";
        controller.qrText = "WIFI:T:WPA;S:Example;P:secret;;";
        compare(findChild(app, "qrResultText").text, "Example");
        compare(deck.qrActions[0].name, "Scan again");
        keyClick(Qt.Key_Return);
        compare(controller.qrText, "");
        verify(deck.qrMode);
        controller.qrKind = "contact";
        controller.qrText = "BEGIN:VCARD\nFN:Example\nEND:VCARD";
        verify(app.handleBack());
        verify(!deck.qrMode);
        compare(controller.qrText, "");
        keyClick(Qt.Key_V);
        tryVerify(() => controller.isRecording);
        keyClick(Qt.Key_Q);
        verify(!deck.qrMode);
        keyClick(Qt.Key_V);
        tryVerify(() => !controller.isRecording);
    }

    function test_q25PhotoPreviewPrefersPanelSizedStream() {
        const controller = app.camera.controller;
        controller.backendId = "zinwa-q25";
        const view = app.cameraPage.captureView;
        const sizes = [Qt.size(1440, 1080), Qt.size(960, 720), Qt.size(640, 480)];
        compare(view._pickQ25Preview(sizes, 4 / 3, 700), Qt.size(960, 720));
        compare(view._pickQ25Preview(sizes, 4 / 3, 450), Qt.size(640, 480));
        compare(view._pickQ25Preview(sizes, 4 / 3, 1080), Qt.size(1440, 1080));
        compare(view._pickQ25Preview(sizes, 4 / 3, 1200), null);
        compare(view._pickQ25Preview(sizes, 16 / 9, 450), null);
    }

    function test_theLastPicture() {
        keyClick(Qt.Key_Space);
        tryVerify(() => !app.cameraPage.captureView.captureBusy);
        keyClick(Qt.Key_G);
        tryVerify(() => app.galleryActive, 3000);
        keyClick(Qt.Key_G);
        tryVerify(() => app.cameraPage.captureModeActive);
    }
}
