import MarathonOS.Shell
import QtQuick

Item {
    id: root

    property bool loadAsync: true
    property string source: ""
    // With SableOS's look, its line icon for an app of the system's.
    readonly property string shown: SableLook.on && SableLook.glyphAt(source) || source
    property int size: 24
    property color color: MColors.textPrimary

    readonly property bool isImage: shown.indexOf("/") >= 0 || shown.indexOf("file:") >= 0 || shown.indexOf("qrc:") >= 0

    readonly property bool isSvg: source.endsWith(".svg")
    readonly property int status: imageItem.status

    readonly property string imageSource: {
        if (!isImage)
            return "";

        if (isSvg) {
            var svgPath = source;
            if (svgPath.startsWith("file://"))
                svgPath = svgPath.substring("file://".length);

            if (svgPath.startsWith("qrc:/"))
                svgPath = svgPath.substring("qrc:".length);

            if (svgPath.startsWith(":/"))
                svgPath = svgPath.substring(1);

            if (!svgPath.startsWith("/"))
                svgPath = "/" + svgPath;

            return "image://svg" + svgPath;
        }

        if (source.startsWith("/") && !source.startsWith("file://"))
            return "file://" + source;

        return source;
    }

    width: size
    height: size

    // Decorative: the interactive parent (tile, list item) carries the
    // Accessible.name. Skip so screen readers don't double-announce.
    Accessible.ignored: true

    Image {
        id: imageItem

        anchors.fill: parent
        source: root.imageSource
        visible: root.isImage
        sourceSize: Qt.size(root.size, root.size)
        fillMode: Image.PreserveAspectFit
        smooth: true
        asynchronous: root.loadAsync
        cache: true
    }

    GlyphIcon {
        anchors.centerIn: parent
        name: !root.isImage ? root.shown : ""
        size: root.size
        visible: !root.isImage
        color: root.color
    }
}
