// SPDX-License-Identifier: Apache-2.0
import QtQml
import QtQuick
import QtQuick.Controls
import Sable.Health

Rectangle {
    id: chart
    property bool showGraph: true
    required property int series
    required property color accent
    required property color surface
    required property color ink
    required property color secondary
    readonly property var samples: visible ? (series === 0 ? HealthModel.stepsHistory : HealthModel.restingHistory) : []
    readonly property bool stale: visible && (series === 0 ? HealthModel.stepsHistoryStale : HealthModel.restingHistoryStale)
    function number(value) {
        return typeof value === "number" && isFinite(value) && value >= 0;
    }
    readonly property var numeric: samples.filter(value => chart.number(value))
    readonly property real lowerBound: series === 0 || numeric.length === 0 ? 0 : Math.max(0, Math.min.apply(null, numeric) - 5)
    readonly property real upperBound: numeric.length === 0 ? 1 : Math.max(lowerBound + 1, Math.max.apply(null, numeric) + (series === 0 ? 0 : 5))
    implicitHeight: body.implicitHeight + 24
    radius: 12
    color: surface

    Column {
        id: body
        x: 12
        y: 12
        width: Math.max(0, chart.width - 24)
        spacing: 8
        Label {
            width: body.width
            text: chart.series === 0 ? qsTr("Last 7 days · Steps") : qsTr("Last 7 days · Resting heart rate")
            color: chart.ink
            font.bold: true
            wrapMode: Text.WordWrap
        }
        Label {
            visible: chart.numeric.length === 0
            width: body.width
            wrapMode: Text.WordWrap
            text: qsTr("No numeric history for this window")
            color: chart.secondary
        }
        Canvas {
            id: plot
            visible: chart.showGraph && chart.samples.length === 7 && chart.numeric.length > 0
            width: body.width
            height: 80
            Accessible.role: Accessible.Graphic
            objectName: "historyPlot"
            Accessible.name: qsTr("Google Health · ") + (chart.series === 0 ? qsTr("Steps history") : qsTr("Resting heart rate history"))
            onVisibleChanged: {
                if (visible)
                    requestPaint();
            }
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            Connections {
                target: chart
                function onSamplesChanged() {
                    plot.requestPaint();
                }
                function onAccentChanged() {
                    plot.requestPaint();
                }
                function onLowerBoundChanged() {
                    plot.requestPaint();
                }
                function onUpperBoundChanged() {
                    plot.requestPaint();
                }
            }
            onPaint: {
                if (!visible || width <= 0 || height <= 0)
                    return;
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                if (chart.samples.length !== 7)
                    return;
                const step = width / 7;
                ctx.fillStyle = chart.accent;
                ctx.strokeStyle = chart.accent;
                ctx.lineWidth = 2;
                if (chart.series === 0) {
                    for (let i = 0; i < 7; ++i) {
                        if (!chart.number(chart.samples[i]))
                            continue;
                        const barHeight = Math.max(1, chart.samples[i] / chart.upperBound * (height - 8));
                        ctx.fillRect(i * step + step * 0.2, height - 4 - barHeight, step * 0.6, barHeight);
                    }
                } else {
                    ctx.beginPath();
                    let pen = false;
                    for (let i = 0; i < 7; ++i) {
                        if (!chart.number(chart.samples[i])) {
                            pen = false;
                            continue;
                        }
                        const x = (i + 0.5) * step;
                        const y = height - 4 - (chart.samples[i] - chart.lowerBound) / (chart.upperBound - chart.lowerBound) * (height - 8);
                        if (pen)
                            ctx.lineTo(x, y);
                        else
                            ctx.moveTo(x, y);
                        pen = true;
                    }
                    ctx.stroke();
                    for (let i = 0; i < 7; ++i) {
                        if (!chart.number(chart.samples[i]))
                            continue;
                        const x = (i + 0.5) * step;
                        const y = height - 4 - (chart.samples[i] - chart.lowerBound) / (chart.upperBound - chart.lowerBound) * (height - 8);
                        ctx.beginPath();
                        ctx.arc(x, y, 3, 0, Math.PI * 2);
                        ctx.fill();
                    }
                }
            }
        }
        Label {
            objectName: "historyValues"
            visible: chart.samples.length === 7
            width: body.width
            text: (chart.stale ? qsTr("Google Health · previous sync · oldest to newest: ") : qsTr("Google Health · oldest to newest: ")) + chart.samples.map(value => chart.number(value) ? String(value) : "—").join(" · ")
            color: chart.secondary
            wrapMode: Text.WordWrap
        }
        Label {
            visible: chart.samples.length === 7 && chart.numeric.length < 7
            width: body.width
            text: qsTr("— / blank: no reading")
            color: chart.secondary
            wrapMode: Text.Wrap
        }
    }
}
