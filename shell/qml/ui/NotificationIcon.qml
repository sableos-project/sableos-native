import "PhosphorGlyphs.js" as Phosphor
import MarathonOS.Shell
import QtQuick
import Marathon.Silica 1.0 as Silica

// A notification's icon: its image (data URL, path or URL) or a glyph or
// theme icon by name; else its freedesktop category's glyph, else fallback.
Item {
    id: root

    property string source: ""
    property string category: ""
    property string fallback: "bell"
    property real size: 24
    property color color: MColors.textPrimary
    // Kept through a reload at a new size: the lock screen sizes the icon by it.
    readonly property bool hasImage: _loaded
    property bool _loaded: false
    // Marathon OS's own notices (the updater) carry its mark as a glyph.
    readonly property bool isMark: shown === "marathon-mark"
    readonly property bool isGlyph: !!Phosphor.Glyphs[shown] || isMark
    // SableOS's look has a line icon for the updater and the system's apps.
    readonly property string shown: !SableLook.on ? source : source === "marathon-mark" ? "device-mobile" : SableLook.glyphAt(source) || source
    readonly property var categoryGlyphs: ({
            "call": "phone",
            "device": "device-mobile",
            "email": "mail",
            "im": "chat-circle",
            "network": "wifi-high",
            "presence": "user",
            "transfer": "download"
        })
    readonly property string glyph: isGlyph ? shown : categoryGlyphs[category.split(".")[0]] || fallback

    implicitWidth: size
    implicitHeight: size

    Image {
        id: image

        anchors.fill: parent
        source: root.shown === "" || root.isGlyph ? "" : root.shown.startsWith("/") ? "file://" + root.shown : root.shown.indexOf(":") > 0 ? root.shown : "image://theme/" + root.shown
        sourceSize.width: width
        sourceSize.height: height
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        visible: root.hasImage
        onSourceChanged: root._loaded = false
        onStatusChanged: {
            if (status === Image.Ready && implicitWidth > 0)
                root._loaded = true;
            else if (status === Image.Error || status === Image.Null)
                root._loaded = false;
        }
    }

    Silica.MarathonMark {
        anchors.centerIn: parent
        visible: root.isMark
        // As wide as Phosphor's circled glyphs: 208 of 256.
        size: Math.round(root.size * 0.8125)
        monochrome: true
        color: root.color
    }

    GlyphIcon {
        anchors.centerIn: parent
        visible: !root.hasImage && !root.isMark
        name: root.glyph
        size: root.size
        color: root.color
    }
}
