import QtQuick

// The one place that says how large a design unit is, for every SableOS app.
// A unit is the phone's DPI / 160 pixels, times the owner's interface size, as
// in the shell (SableLook.dp). The DPI is the phone's, in
// devices/<vendor>/<phone>/device.toml, so an app names no phone and no width:
//
//     readonly property real u: units.u
//     ScreenUnits { id: units; across: page.width; down: page.height }
QtObject {
    id: units

    // The page's or window's size in px.
    property real across: 0
    property real down: across

    // Fewer units than this across and the bars' names no longer fit: a very
    // large interface size, or half a screen, gets smaller units instead.
    readonly property real fewest: 340
    // The design's own width, for where nothing tells the DPI (tests, a PC).
    readonly property real drawn: 412

    // qmllint disable unqualified
    property real dpi: typeof MARATHON_DPI !== "undefined" ? MARATHON_DPI : 0
    property real size: typeof MARATHON_USER_SCALE !== "undefined" && MARATHON_USER_SCALE > 0 ? MARATHON_USER_SCALE : 1
    // qmllint enable unqualified

    readonly property real u: dpi > 0 ? Math.min(dpi / 160 * size, across / fewest) : across / drawn

    // The room there is, in units, and what a page may lay out by it.
    readonly property real unitsAcross: u > 0 ? across / u : 0
    readonly property real unitsDown: u > 0 ? down / u : 0
    readonly property bool tall: unitsDown > unitsAcross * 1.2
    readonly property bool wide: unitsAcross >= 520
}
