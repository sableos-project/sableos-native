// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

Rectangle {
    id: chart
    objectName: "rangeChart"
    required property var rows
    required property int plotType
    required property string unit
    required property color ink
    required property color secondary
    required property color surface
    required property color accent
    property int selectedIndex: 0
    readonly property var selectedRow: rows.length > 0 ? rows[Math.max(0, Math.min(selectedIndex, rows.length - 1))] : ({})
    readonly property var numeric: rows.map(function (row) {
        return row.plot;
    }).filter(function (value) {
        return chart.number(value);
    })
    readonly property real minimum: numeric.length ? Math.min.apply(null, numeric) : 0
    readonly property real maximum: numeric.length ? Math.max.apply(null, numeric) : 1
    readonly property real padding: Math.max(1, maximum - minimum) * 0.1
    readonly property real lower: plotType === 0 ? 0 : minimum - padding
    readonly property real upper: Math.max(lower + 1, maximum + padding)
    color: surface
    radius: 12
    implicitHeight: body.implicitHeight + 24
    activeFocusOnTab: true
    border.width: activeFocus ? 2 : 0
    border.color: accent
    Accessible.role: Accessible.Graphic
    Accessible.name: rows.length ? (selectedRow.date || "") + ": " + (selectedRow.value || "—") + ". " + (selectedRow.detail || "") : qsTr("No history loaded")

    function number(value) {
        return typeof value === "number" && isFinite(value);
    }
    function select(index) {
        selectedIndex = Math.max(0, Math.min(rows.length - 1, index));
    }
    onRowsChanged: {
        selectedIndex = Math.max(0, rows.length - 1);
        plot.requestPaint();
    }
    onSelectedIndexChanged: plot.requestPaint()
    onAccentChanged: plot.requestPaint()
    Keys.onPressed: function (event) {
        if (event.modifiers !== Qt.NoModifier || rows.length === 0)
            return;
        if (event.key === Qt.Key_Left)
            select(selectedIndex - 1);
        else if (event.key === Qt.Key_Right)
            select(selectedIndex + 1);
        else if (event.key === Qt.Key_Home)
            select(0);
        else if (event.key === Qt.Key_End)
            select(rows.length - 1);
        else
            return;
        event.accepted = true;
    }
    Column {
        id: body
        x: 12
        y: 12
        width: Math.max(0, chart.width - 24)
        spacing: 8
        Canvas {
            id: plot
            objectName: "rangePlot"
            width: body.width
            height: 120
            visible: chart.numeric.length > 0
            onVisibleChanged: {
                if (visible)
                    requestPaint();
            }
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                if (chart.rows.length === 0 || chart.numeric.length === 0)
                    return;
                const step = width / chart.rows.length;
                ctx.fillStyle = chart.accent;
                ctx.strokeStyle = chart.accent;
                ctx.lineWidth = 2;
                let pen = false;
                ctx.beginPath();
                for (let i = 0; i < chart.rows.length; ++i) {
                    const value = chart.rows[i].plot;
                    if (!chart.number(value)) {
                        pen = false;
                        continue;
                    }
                    const x = (i + 0.5) * step;
                    const y = height - 5 - (value - chart.lower) / (chart.upper - chart.lower) * (height - 10);
                    if (chart.plotType === 0)
                        ctx.fillRect(x - step * 0.32, y, Math.max(1, step * 0.64), height - 5 - y);
                    else {
                        if (pen)
                            ctx.lineTo(x, y);
                        else
                            ctx.moveTo(x, y);
                        pen = true;
                    }
                }
                ctx.stroke();
                if (chart.plotType !== 0) {
                    for (let i = 0; i < chart.rows.length; ++i) {
                        const value = chart.rows[i].plot;
                        if (!chart.number(value))
                            continue;
                        const x = (i + 0.5) * step;
                        const y = height - 5 - (value - chart.lower) / (chart.upper - chart.lower) * (height - 10);
                        ctx.beginPath();
                        ctx.arc(x, y, 2.5, 0, Math.PI * 2);
                        ctx.fill();
                    }
                }
                const selected = chart.selectedRow.plot;
                if (chart.number(selected)) {
                    const x = (chart.selectedIndex + 0.5) * step;
                    const y = height - 5 - (selected - chart.lower) / (chart.upper - chart.lower) * (height - 10);
                    ctx.beginPath();
                    ctx.arc(x, y, 4, 0, Math.PI * 2);
                    ctx.fill();
                }
            }
            MouseArea {
                anchors.fill: parent
                onClicked: function (mouse) {
                    chart.forceActiveFocus(Qt.MouseFocusReason);
                    chart.select(Math.floor(mouse.x / Math.max(1, plot.width) * chart.rows.length));
                }
            }
        }
        Label {
            visible: chart.rows.length > 0 && chart.numeric.length === 0
            width: body.width
            text: qsTr("No numeric readings in this window")
            color: chart.secondary
            wrapMode: Text.Wrap
        }
        Label {
            objectName: "rangeSelectedValue"
            width: body.width
            text: chart.rows.length ? (chart.selectedRow.date || "") + " · " + (chart.selectedRow.value || "—") : qsTr("No history loaded")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: chart.ink
            font.bold: true
        }
        Label {
            width: body.width
            text: chart.rows.length ? (chart.selectedRow.detail || "") : qsTr("Connect Google Health to explore your history.")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: chart.secondary
        }
        Label {
            width: body.width
            text: chart.rows.length ? chart.rows[0].date + " → " + chart.rows[chart.rows.length - 1].date + " · " + chart.unit : ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: chart.secondary
        }
        Label {
            width: body.width
            text: qsTr("Gaps mean no single numeric reading. Select a day, or use Left/Right while the graph has focus.")
            wrapMode: Text.Wrap
            color: chart.secondary
        }
    }
}
