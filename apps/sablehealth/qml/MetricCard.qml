// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Sable.Health

Rectangle {
    id: card
    objectName: "metricCard" + metricId
    required property int metricId
    required property color surface
    required property color ink
    required property color secondary
    required property color accent
    property bool showGraph: true
    readonly property var metric: HealthModel.metricRows[metricId] || HealthModel.metric(metricId, false)
    radius: 12
    color: surface
    implicitHeight: column.implicitHeight + 20
    implicitWidth: 140
    Accessible.role: Accessible.StaticText
    Accessible.name: metric.name + ": " + metric.value + ", " + metric.detail

    Column {
        id: column
        x: 10
        y: 10
        width: Math.max(0, card.width - 20)
        spacing: 4

        Label {
            textFormat: Text.PlainText
            text: card.metric.name
            color: card.secondary
            wrapMode: Text.WordWrap
            width: column.width
        }
        SleepGraph {
            id: chronology
            visible: card.showGraph && card.metricId === 3 && periods.length > 0
            width: column.width
            compact: true
            timeline: card.visible && card.showGraph && card.metricId === 3 ? HealthModel.primarySleepTimeline : ({})
            ink: card.ink
            secondary: card.secondary
            accent: card.accent
            surface: card.surface
        }
        Row {
            id: sleepStrip
            visible: card.showGraph && card.metric.graph === 2 && chronology.periods.length === 0 && HealthModel.stageSegments.length > 0
            width: column.width
            height: 20
            spacing: 2
            Repeater {
                id: segments
                model: sleepStrip.visible ? HealthModel.stageSegments : []
                delegate: Rectangle {
                    required property var modelData
                    width: Math.max(0, (sleepStrip.width - Math.max(0, segments.count - 1) * sleepStrip.spacing) * modelData.duration / modelData.total)
                    height: 18
                    radius: 2
                    color: modelData.stage === 0 ? "#D6A34F" : modelData.stage === 2 ? card.accent : modelData.stage === 3 ? "#8F74C5" : Qt.rgba(card.accent.r, card.accent.g, card.accent.b, 0.35)
                }
            }
        }
        Label {
            visible: card.showGraph && card.metric.graph === 2 && chronology.periods.length === 0 && HealthModel.stageSegments.length > 0
            text: qsTr("Reported stage totals · not a timeline")
            color: card.secondary
            wrapMode: Text.WordWrap
            width: column.width
        }
        Label {
            objectName: "metricValue"
            textFormat: Text.PlainText
            text: card.metric.value
            color: card.ink
            font.pixelSize: card.metricId === 3 || card.metric.multiple === true ? 14 : 25
            font.weight: Font.DemiBold
            wrapMode: Text.WordWrap
            width: column.width
        }
        Canvas {
            id: goalRing
            objectName: "stepsGoalRing"
            readonly property real progress: card.visible && card.showGraph && card.metricId === 0 ? HealthModel.stepGoalProgress : -1
            visible: card.showGraph && card.metricId === 0 && progress >= 0
            width: column.width
            height: 42
            Accessible.role: Accessible.Graphic
            Accessible.name: qsTr("Daily step goal progress")
            onVisibleChanged: {
                if (visible)
                    requestPaint();
            }
            onProgressChanged: requestPaint()
            onWidthChanged: requestPaint()
            Connections {
                target: card
                function onAccentChanged() {
                    goalRing.requestPaint();
                }
            }
            onPaint: {
                if (!visible || width <= 0 || height <= 0)
                    return;
                const c = getContext("2d");
                c.clearRect(0, 0, width, height);
                if (progress < 0)
                    return;
                const r = Math.max(1, Math.min(width, height) / 2 - 4);
                c.lineWidth = 5;
                c.strokeStyle = card.secondary;
                c.beginPath();
                c.arc(width / 2, height / 2, r, 0, 2 * Math.PI);
                c.stroke();
                if (progress > 0) {
                    c.strokeStyle = card.accent;
                    c.beginPath();
                    c.arc(width / 2, height / 2, r, -Math.PI / 2, (Math.min(1, progress) * 2 - 0.5) * Math.PI);
                    c.stroke();
                }
            }
        }
        Label {
            visible: goalRing.visible
            width: column.width
            text: qsTr("%1% · %2 goal").arg(Math.round(goalRing.progress * 100)).arg(HealthModel.stepGoal)
            color: card.secondary
            wrapMode: Text.Wrap
        }
        Label {
            objectName: "stepGraphUnavailable"
            visible: card.visible && card.showGraph && card.metricId === 0 && !goalRing.visible
            width: column.width
            text: HealthModel.stepGoal > 0 ? qsTr("Step progress unavailable") : qsTr("Set a step goal in Settings to show progress")
            color: card.secondary
            wrapMode: Text.Wrap
        }
        Label {
            objectName: "metricDetail"
            textFormat: Text.PlainText
            text: card.metric.detail
            color: card.secondary
            wrapMode: Text.Wrap
            width: column.width
        }
    }
}
