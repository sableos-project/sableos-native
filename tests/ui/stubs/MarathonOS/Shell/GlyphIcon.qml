import QtQuick

Item {
    property string name
    property real size
    property color color
    property string weight: "thin"

    // A Phosphor glyph's advance is its em.
    implicitWidth: size
    implicitHeight: size
}
