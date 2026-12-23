import QtQuick
import "Look.js" as Look

// One of Phosphor's line icons, by its name in Look.js.
Text {
    id: icon

    property string name
    property real size

    text: Look.glyphs[name] || ""
    color: Look.ink
    font.family: icons.name
    font.pixelSize: size
    Accessible.ignored: true

    FontLoader {
        id: icons
        source: Qt.resolvedUrl("fonts/SableIcons.ttf")
    }
}
