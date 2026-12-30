import QtQuick

// The C++ CameraController's QML surface, with two back cameras and a front
// one that has no 16:9 mode.
QtObject {
    enum FocusState {
        FocusUnlocked,
        FocusSearching,
        FocusLocked
    }

    property string backendId: "generic"
    property bool fullFramePreferred: backendId === "zinwa-q25"
    property bool photoProcessingSupported: backendId === "zinwa-q25" && cameraId !== "wide"
    property int photoStyle: 0
    property bool noiseReduction: false
    property QtObject videoSink: null
    property bool discovered: false
    property bool active: false
    property bool none: false
    readonly property int cameraCount: discovered && !none ? cameras.length : 0
    readonly property var cameras: discovered ? [
        {
            id: "back",
            description: "Back camera",
            position: 1,
            rotation: 90
        },
        {
            id: "wide",
            description: "Back camera",
            position: 1,
            rotation: 90
        },
        {
            id: "front",
            description: "Front camera",
            position: 2,
            rotation: 270
        }
    ] : []
    readonly property string defaultCameraId: discovered ? "back" : ""
    property string cameraId
    readonly property var previewResolutions: cameraId === "front" ? [Qt.size(1280, 960), Qt.size(640, 480)] : [Qt.size(1920, 1080), Qt.size(1280, 960), Qt.size(640, 480)]
    property size viewfinderResolution: Qt.size(-1, -1)
    property real zoomLevel: 1
    readonly property real maxZoom: 4
    property int flashMode: 1
    readonly property bool flashAvailable: false
    readonly property var photoResolutions: [Qt.size(4000, 3000), Qt.size(1920, 1080)]
    property size photoResolution: Qt.size(-1, -1)
    property bool isRecording: false
    property int lastVideoFormat: -1
    property int lastVideoRotation: -1
    property string lastVideoPath: ""
    readonly property bool takingStill: false
    property bool squarePhotos: false
    property bool hardwareIsp: false
    property var photos: []
    readonly property bool focusSupported: false
    property int focusState: CameraController.FocusUnlocked
    readonly property string viewfinderCameraId: active ? cameraId : ""
    readonly property int viewfinderRotation: 90
    readonly property bool exposureSupported: true
    property real exposureCompensation: 0
    readonly property bool exposureLockSupported: true
    property bool exposureLocked: false
    property string wifiCode: ""
    property string code: ""
    property bool qrScanEnabled: false
    property string qrText: ""
    property string qrKind: ""
    property int qrCopies: 0
    property int qrOpens: 0

    signal qrResultChanged

    onQrTextChanged: qrResultChanged()
    onQrKindChanged: qrResultChanged()
    onQrScanEnabledChanged: {
        if (!qrScanEnabled)
            resetQrResult();
    }

    function resetQrResult() {
        qrText = "";
        qrKind = "";
    }
    function copyQrResult() {
        if (!qrScanEnabled || qrText === "" || qrKind === "wifi")
            return false;
        ++qrCopies;
        return true;
    }
    function openQrWebsite() {
        if (!qrScanEnabled || qrKind !== "website")
            return false;
        ++qrOpens;
        return true;
    }

    signal readyChanged
    signal viewfinderRestarted
    signal errorOccurred(string message)
    signal photoExposed
    signal photoSaved(string url)
    signal videoSaved(string url)

    onDiscoveredChanged: readyChanged()

    function discover() {
        discovered = true;
    }
    function start() {
        active = discovered;
    }
    function stop() {
        qrScanEnabled = false;
        active = false;
    }
    function release() {
        qrScanEnabled = false;
        active = false;
    }
    function capturePhoto(path, rotation) {
        photos = photos.concat([path]);
        photoExposed();
        photoSaved("file://" + path);
    }
    function startRecording(path, posterPath, rotation, framing) {
        lastVideoFormat = framing;
        lastVideoRotation = rotation;
        lastVideoPath = path;
        Qt.callLater(() => isRecording = true);
    }
    function stopRecording() {
        isRecording = false;
        videoSaved("file://" + lastVideoPath);
    }
    function focusOnPoint(x, y) {
    }
    function meterAt(x, y) {
    }
    function meterWholeFrame() {
    }
    function unlockFocus() {
        focusState = CameraController.FocusUnlocked;
    }
}
