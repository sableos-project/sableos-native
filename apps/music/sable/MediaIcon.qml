import QtQuick
import "Look.js" as Look

// One of Phosphor's line icons, by its name in Look.js.
Text {
    id: icon

    property string name
    property real size
    property bool filled

    text: Look.glyphs[name] || ""
    color: Look.ink
    font.family: filled && Look.filled.indexOf(name) >= 0 ? solid.name : light.name
    font.pixelSize: size
    Accessible.ignored: true

    FontLoader {
        id: light
        source: Qt.resolvedUrl("fonts/MediaIcons.ttf")
    }
    FontLoader {
        id: solid
        source: Qt.resolvedUrl("fonts/MediaIconsFill.ttf")
    }
}
