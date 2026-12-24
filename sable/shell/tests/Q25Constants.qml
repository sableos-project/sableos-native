pragma Singleton
// The Zinwa Q25 at interface size 100 %, at the 280 DPI q25-shell.sh sets.
import QtQml

QtObject {
    readonly property real scaleFactor: 1.75
    property real touchTargetMinimum: 44
    readonly property real dpi: 280
    readonly property real pixelsPerMm: dpi / 25.4
    readonly property real spacingSmall: 10
    readonly property real gestureSwipeShort: 140
    readonly property real gestureSwipeLong: 263
    property real screenWidth: 720
    readonly property real screenHeight: 720
    readonly property bool isSquareScreen: true
    property bool isTallScreen: false
    property rect displayCutout: Qt.rect(0, 0, 0, 0)
    readonly property real statusBarHeight: 63
    readonly property real navBarHeight: 53
    readonly property real quickSettingsDismissThreshold: 0.3
    readonly property bool liveBlur: true
    readonly property bool gpuHdr: false
    readonly property int animationSlow: 0
    readonly property real bottomBarHeight: 98
    readonly property bool enableAnimations: false
    readonly property real safeAreaTop: 0
    readonly property real safeAreaLeft: 0
    readonly property real safeAreaRight: 0
    readonly property real safeAreaBottom: 0
    readonly property bool navBarShown: false
    readonly property int zIndexBackground: 0
    readonly property int zIndexLockScreen: 1000
    readonly property int zIndexModalOverlay: 2000
    readonly property int zIndexKeyboard: 3000
}
