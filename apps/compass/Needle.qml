import QtQuick
import QtQuick.Shapes
import "sable/ui/Look.js" as Look

// The needle, a long diamond with a ridge: light on one side, dark on the
// other. `flat` is its shadow.
Item {
    id: needle

    property bool flat: false

    component Facet: ShapePath {
        property real tip
        property real side

        strokeWidth: -1
        startX: needle.width / 2
        startY: needle.height * (0.5 + tip)
        PathLine {
            x: needle.width * (0.5 + side)
            y: needle.height / 2
        }
        PathLine {
            x: needle.width / 2
            y: needle.height / 2
        }
    }

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        opacity: needle.flat ? 0.55 : 1

        Facet {
            tip: -0.36
            side: -0.055
            fillColor: needle.flat ? Look.black : "#6FC1EE"
        }
        Facet {
            tip: -0.36
            side: 0.055
            fillColor: needle.flat ? Look.black : "#1B75A8"
        }
        Facet {
            tip: 0.36
            side: -0.055
            fillColor: needle.flat ? Look.black : "#C9CDD2"
        }
        Facet {
            tip: 0.36
            side: 0.055
            fillColor: needle.flat ? Look.black : "#6B7178"
        }
    }
    Rectangle {
        anchors.centerIn: parent
        width: parent.width * 0.06
        height: width
        radius: width / 2
        visible: !needle.flat
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#FFFFFF"
            }
            GradientStop {
                position: 1
                color: "#7A828A"
            }
        }
    }
}
