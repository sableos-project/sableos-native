// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Sable.Health

Column {
    id: screen
    objectName: "historyScreen"
    required property color ink
    required property color secondary
    required property color surface
    required property color accent
    function closeDropdown() {
        if (!metricPicker.popup.visible)
            return false;
        metricPicker.popup.close();
        return true;
    }
    property bool graphMode: true
    required property bool allowEarlierDates
    signal exploreEarlier
    spacing: 8
    Flow {
        id: filters
        width: screen.width
        spacing: 5
        readonly property bool sideBySide: width >= 340
        Row {
            id: periods
            width: filters.sideBySide ? Math.min(180, Math.floor(filters.width * 0.48)) : filters.width
            spacing: 3
            Repeater {
                model: [7, 30, 90]
                delegate: ActionButton {
                    required property int modelData
                    objectName: "historyDays" + modelData
                    text: qsTr("%1d").arg(modelData)
                    Accessible.name: qsTr("%1 days").arg(modelData)
                    width: Math.floor((periods.width - 2 * periods.spacing) / 3)
                    selectionControl: true
                    selected: HealthModel.rangeDays === modelData
                    ink: screen.ink
                    surface: screen.surface
                    accent: screen.accent
                    onClicked: HealthModel.rangeDays = modelData
                }
            }
        }
        ComboBox {
            id: metricPicker
            objectName: "historyMetricPicker"
            width: filters.sideBySide ? filters.width - periods.width - filters.spacing : filters.width
            height: Math.max(48, implicitHeight)
            model: HealthModel.rangeMetrics
            textRole: "name"
            valueRole: "id"
            currentIndex: HealthModel.rangeMetricIndex
            Accessible.name: qsTr("History metric")
            popup.width: screen.width
            popup.x: -metricPicker.x
            onActivated: HealthModel.rangeMetric = currentValue
        }
    }
    RangeChart {
        visible: screen.graphMode
        width: screen.width
        rows: screen.visible && screen.graphMode ? HealthModel.rangeRows : []
        plotType: HealthModel.rangePlot
        unit: HealthModel.rangeUnit
        ink: screen.ink
        secondary: screen.secondary
        surface: screen.surface
        accent: screen.accent
    }
    Label {
        width: screen.width
        text: qsTr("Window ends %1").arg(HealthModel.rangeEndDate)
        wrapMode: Text.Wrap
        color: screen.secondary
    }
    Row {
        id: dates
        visible: screen.allowEarlierDates
        width: screen.width
        spacing: 5
        ActionButton {
            objectName: "historyPreviousDay"
            text: qsTr("Previous day")
            width: Math.floor((dates.width - 2 * dates.spacing) / 3)
            enabled: HealthModel.rangeDayOffset < 365
            ink: screen.ink
            surface: screen.surface
            accent: screen.accent
            onClicked: HealthModel.rangeDayOffset += 1
        }
        ActionButton {
            objectName: "historyToday"
            text: qsTr("Latest")
            width: Math.floor((dates.width - 2 * dates.spacing) / 3)
            ink: screen.ink
            surface: screen.surface
            accent: screen.accent
            onClicked: HealthModel.rangeDayOffset = 0
        }
        ActionButton {
            objectName: "historyNextDay"
            text: qsTr("Next day")
            width: Math.floor((dates.width - 2 * dates.spacing) / 3)
            enabled: HealthModel.rangeDayOffset > 0
            ink: screen.ink
            surface: screen.surface
            accent: screen.accent
            onClicked: HealthModel.rangeDayOffset -= 1
        }
    }
    ActionButton {
        objectName: "exploreHistoryButton"
        visible: !screen.allowEarlierDates
        width: screen.width
        text: qsTr("Explore earlier dates")
        ink: screen.ink
        surface: screen.surface
        accent: screen.accent
        onClicked: screen.exploreEarlier()
    }
    Rectangle {
        id: summaryCard
        objectName: "historyAnalytics"
        width: screen.width
        color: screen.surface
        radius: 12
        implicitHeight: statsColumn.implicitHeight + 20
        readonly property var analysis: screen.visible ? HealthModel.rangeAnalytics : ({})
        Column {
            id: statsColumn
            x: 10
            y: 10
            width: Math.max(1, summaryCard.width - 20)
            spacing: 5
            Label {
                width: statsColumn.width
                text: qsTr("Observed-day summary")
                font.bold: true
                color: screen.ink
                wrapMode: Text.Wrap
            }
            Label {
                objectName: "historyAnalyticsValues"
                visible: summaryCard.analysis.state === 2
                width: statsColumn.width
                text: visible ? qsTr("Mean %1 · Min %2 · Max %3").arg(summaryCard.analysis.mean).arg(summaryCard.analysis.minimum).arg(summaryCard.analysis.maximum) : ""
                textFormat: Text.PlainText
                font.bold: true
                color: screen.ink
                wrapMode: Text.Wrap
            }
            Label {
                objectName: "historyAnalyticsCoverage"
                visible: !!summaryCard.analysis.coverage
                width: statsColumn.width
                text: summaryCard.analysis.coverage || ""
                textFormat: Text.PlainText
                color: screen.secondary
                wrapMode: Text.Wrap
            }
            Label {
                objectName: "historyAnalyticsCaption"
                width: statsColumn.width
                text: summaryCard.analysis.caption || qsTr("No current validated history window.")
                textFormat: Text.PlainText
                color: screen.secondary
                wrapMode: Text.Wrap
            }
            Label {
                visible: !!summaryCard.analysis.source
                width: statsColumn.width
                text: summaryCard.analysis.source || ""
                textFormat: Text.PlainText
                color: screen.secondary
                wrapMode: Text.Wrap
            }
        }
    }
    Column {
        id: textRows
        objectName: "historyTextRows"
        visible: !screen.graphMode
        width: screen.width
        spacing: 6
        Repeater {
            model: textRows.visible ? HealthModel.rangeRows : []
            delegate: Column {
                id: entry
                required property var modelData
                width: textRows.width
                Label {
                    width: entry.width
                    text: entry.modelData.date + " · " + entry.modelData.value
                    color: screen.ink
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.bold: true
                }
                Label {
                    width: entry.width
                    text: entry.modelData.detail
                    color: screen.secondary
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                }
            }
        }
    }
    Label {
        width: screen.width
        text: qsTr("Daily Google Health records; source devices may be combined. Sleep uses its wake date. SpO₂ uses its provider UTC date. Today's activity is in progress.")
        wrapMode: Text.Wrap
        color: screen.secondary
    }
}
