// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

Column {
    id: graph
    required property var timeline
    required property color accent
    required property color secondary
    required property color ink
    required property color surface
    property bool compact: false
    property string mode: "Timeline"
    readonly property var periods: timeline.periods || []
    readonly property var totals: timeline.totals || []
    visible: periods.length > 0
    spacing: 5

    function stageColor(type) {
        switch (type) {
        case "AWAKE":
            return "#D69342";
        case "LIGHT":
            return "#58B9CD";
        case "DEEP":
            return "#246D9C";
        case "REM":
            return "#9475C4";
        case "ASLEEP":
            return "#5B9D84";
        case "RESTLESS":
            return "#BE807A";
        default:
            return graph.secondary;
        }
    }
    readonly property var laneTypes: ["AWAKE", "REM", "LIGHT", "DEEP", "ASLEEP", "RESTLESS", "UNKNOWN"]
    readonly property var activeLanes: laneTypes.filter(type => periods.some(p => p.type === type))
    Row {
        visible: !graph.compact && graph.mode === "Timeline"
        width: graph.width
        spacing: 5
        Column {
            width: 66
            Repeater {
                model: graph.activeLanes
                Label {
                    required property string modelData
                    width: 66
                    height: 23
                    text: modelData === "UNKNOWN" ? qsTr("Other") : modelData.charAt(0) + modelData.slice(1).toLowerCase()
                    font.pixelSize: 11
                    verticalAlignment: Text.AlignVCenter
                    color: graph.secondary
                }
            }
        }
        Canvas {
            id: lanes
            objectName: graph.compact ? "compactSleepTransitionHidden" : "sleepTransitionGraph"
            width: Math.max(1, graph.width - 71)
            height: Math.max(1, graph.activeLanes.length * 23)
            Accessible.role: Accessible.Graphic
            Accessible.name: qsTr("Sleep stages, ordered by elapsed time; blank spaces are unreported")
            onVisibleChanged: {
                if (visible)
                    requestPaint();
            }
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            Connections {
                target: graph
                function onPeriodsChanged() {
                    lanes.requestPaint();
                }
                function onSecondaryChanged() {
                    lanes.requestPaint();
                }
                function onActiveLanesChanged() {
                    lanes.requestPaint();
                }
            }
            onPaint: {
                if (!visible || width <= 0 || height <= 0)
                    return;
                const c = getContext("2d");
                c.clearRect(0, 0, width, height);
                let previous = null;
                for (const p of graph.periods) {
                    const y = graph.activeLanes.indexOf(p.type) * 23 + 11.5;
                    const x = width * p.offset, w = width * p.fraction;
                    if (previous && Math.abs(previous.offset + previous.fraction - p.offset) < 0.0000001) {
                        c.strokeStyle = graph.secondary;
                        c.lineWidth = 1;
                        c.beginPath();
                        c.moveTo(x, graph.activeLanes.indexOf(previous.type) * 23 + 11.5);
                        c.lineTo(x, y);
                        c.stroke();
                    }
                    c.fillStyle = graph.stageColor(p.type);
                    c.fillRect(x, y - 7, w, 14);
                    previous = p;
                }
            }
        }
    }
    Canvas {
        id: overview
        objectName: graph.compact ? "sleepChronologyStrip" : "sleepDistribution"
        visible: graph.compact || graph.mode !== "Timeline"
        width: graph.width
        height: graph.compact || graph.mode === "Stacked" ? 20 : 96
        Accessible.role: Accessible.Graphic
        Accessible.name: graph.compact ? qsTr("Actual reported sleep intervals in time order") : qsTr("Duration distribution of reported timeline, including gaps")
        onVisibleChanged: {
            if (visible)
                requestPaint();
        }
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Connections {
            target: graph
            function onPeriodsChanged() {
                overview.requestPaint();
            }
            function onTotalsChanged() {
                overview.requestPaint();
            }
            function onModeChanged() {
                overview.requestPaint();
            }
            function onSecondaryChanged() {
                overview.requestPaint();
            }
        }
        onPaint: {
            if (!visible || width <= 0 || height <= 0)
                return;
            const c = getContext("2d");
            c.clearRect(0, 0, width, height);
            if (graph.compact) {
                for (const p of graph.periods) {
                    c.fillStyle = graph.stageColor(p.type);
                    c.fillRect(p.offset * width, 1, p.fraction * width, height - 2);
                }
                return;
            }
            let pos = 0;
            for (const p of graph.totals) {
                c.fillStyle = graph.stageColor(p.type);
                c.strokeStyle = graph.stageColor(p.type);
                if (graph.mode === "Stacked") {
                    c.fillRect(pos * width, 1, p.fraction * width, height - 2);
                } else {
                    c.beginPath();
                    c.lineWidth = 15;
                    c.arc(width / 2, height / 2, Math.min(width, height) / 2 - 10, (pos - 0.25) * Math.PI * 2, (pos + p.fraction - 0.25) * Math.PI * 2);
                    c.stroke();
                }
                pos += p.fraction;
            }
        }
    }
    Label {
        width: graph.width
        text: (graph.timeline.start || "").slice(0, 16) + "  →  " + (graph.timeline.end || "").slice(0, 16)
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: graph.secondary
        font.pixelSize: 12
    }
    Label {
        visible: graph.timeline.gap === true || graph.timeline.stale === true
        width: graph.width
        text: (graph.timeline.stale ? qsTr("Previous reading · ") : "") + (graph.timeline.gap ? qsTr("Some periods not reported") : qsTr("Timeline retained"))
        wrapMode: Text.Wrap
        color: graph.secondary
    }
    Flow {
        width: graph.width
        spacing: 8
        Repeater {
            model: graph.totals
            Row {
                id: legend
                required property var modelData
                spacing: 4
                Rectangle {
                    width: 9
                    height: 9
                    radius: 2
                    y: 4
                    color: graph.stageColor(legend.modelData.type)
                }
                Label {
                    text: legend.modelData.label
                    color: graph.ink
                    font.pixelSize: 12
                    textFormat: Text.PlainText
                }
            }
        }
    }
}
