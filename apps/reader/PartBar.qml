import QtQuick
import Sailfish.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// How far along a book is, to drag or to step with Left and Right, with what
// else a finger may want on the page.
FocusScope {
    id: bar

    property real u: 1
    property string title
    property real at: 0 // where the page is, 0 to 1
    property real step: 0.01
    property bool backwards: false // the start is at the right
    property var told: part => ""
    property var actions: []
    property real part: 0 // where the bar is
    property bool open: false
    property Item before: null

    signal went(real part)
    signal picked(string id)

    function show() {
        before = Window.activeFocusItem;
        open = true;
        part = at;
        forceActiveFocus();
    }
    function close() {
        if (!open)
            return;
        settle.stop();
        open = false;
        if (before)
            before.forceActiveFocus();
    }
    function move(to) {
        part = Math.max(0, Math.min(1, to));
        settle.restart();
    }

    anchors.fill: parent
    visible: open
    z: 40
    Keys.onPressed: event => {
        switch (event.key) {
        case Qt.Key_Right:
        case Qt.Key_Left:
            move(part + step * ((event.key === Qt.Key_Right) !== backwards ? 1 : -1));
            break;
        case Qt.Key_Down:
        case Qt.Key_Up:
            move(part + (event.key === Qt.Key_Down ? 1 : -1) * Math.max(0.1, step));
            break;
        default:
            // What is under it moves when the bar has rested.
            if (settle.running)
                bar.went(bar.part);
            close();
        }
        event.accepted = true;
    }

    Timer {
        id: settle

        interval: 250
        onTriggered: bar.went(bar.part)
    }
    MouseArea {
        anchors.fill: parent
        onClicked: bar.close()
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 132 * bar.u
        color: Look.raised

        MouseArea {
            anchors.fill: parent
        }
        Text {
            objectName: "told"
            x: 20 * bar.u
            y: 12 * bar.u
            width: parent.width - 2 * x
            text: bar.told(bar.part)
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 16 * bar.u
        }
        Rectangle {
            id: groove

            x: 24 * bar.u
            y: 58 * bar.u
            width: parent.width - 2 * x
            height: 4 * bar.u
            radius: height / 2
            color: Look.outline

            Rectangle {
                x: bar.backwards ? parent.width - width : 0
                width: parent.width * bar.part
                height: parent.height
                radius: height / 2
                color: Look.accent
            }
            Rectangle {
                x: parent.width * (bar.backwards ? 1 - bar.part : bar.part) - width / 2
                anchors.verticalCenter: parent.verticalCenter
                width: 20 * bar.u
                height: width
                radius: width / 2
                color: Look.ink
            }
        }
        MouseArea {
            function to(x) {
                const part = Math.max(0, Math.min(1, (x - groove.x) / groove.width));
                bar.move(bar.backwards ? 1 - part : part);
            }

            objectName: "groove"
            y: 38 * bar.u
            width: parent.width
            height: 44 * bar.u
            preventStealing: true
            onPressed: mouse => to(mouse.x)
            onPositionChanged: mouse => to(mouse.x)
        }
        ActionBar {
            anchors.bottom: parent.bottom
            width: parent.width
            u: bar.u
            actions: bar.actions
            onPicked: id => bar.picked(id)
        }
    }
}
