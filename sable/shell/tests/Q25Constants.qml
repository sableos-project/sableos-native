pragma Singleton
// The Zinwa Q25 at interface size 100 %.
import QtQml

QtObject {
    readonly property real scaleFactor: 1.5
    property real touchTargetMinimum: 44
    readonly property real dpi: 240
    readonly property real pixelsPerMm: dpi / 25.4
    readonly property real spacingSmall: 10
    readonly property real gestureSwipeShort: 120
    readonly property real gestureSwipeLong: 225
    property real screenWidth: 720
    readonly property real screenHeight: 720
    readonly property bool isSquareScreen: true
    property bool isTallScreen: false
    property rect displayCutout: Qt.rect(0, 0, 0, 0)
    readonly property real statusBarHeight: 42
    readonly property real navBarHeight: 45
    readonly property real quickSettingsDismissThreshold: 0.3
    readonly property bool liveBlur: true
    readonly property bool gpuHdr: false
    readonly property int animationSlow: 0
    readonly property real bottomBarHeight: 66
    readonly property bool enableAnimations: false
    readonly property real safeAreaTop: 0
    readonly property real safeAreaLeft: 0
    readonly property real safeAreaRight: 0
    readonly property real safeAreaBottom: 0
    readonly property int zIndexBackground: 0
    readonly property int zIndexLockScreen: 1000
    readonly property int zIndexModalOverlay: 2000
    readonly property int zIndexKeyboard: 3000
}
