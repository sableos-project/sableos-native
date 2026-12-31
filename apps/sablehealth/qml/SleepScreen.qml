// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Sable.Health

Column {
    id: screen
    objectName: "sleepScreen"
    required property color ink
    required property color secondary
    required property color surface
    required property color accent
    property int session: -1
    property bool graphMode: true
    property Component summaryComponent
    property string chartMode: "Timeline"
    property int journalPage: 0
    readonly property int pageSize: 24
    readonly property var records: visible ? HealthModel.sourceSleepRecords : []
    readonly property var timeline: visible && HealthModel.sessionActive ? (session === -1 ? HealthModel.primarySleepTimeline : session < records.length ? HealthModel.sleepTimeline(session) : ({})) : ({})
    readonly property var periods: timeline.periods || []
    readonly property var visiblePeriods: periods.slice(journalPage * pageSize, (journalPage + 1) * pageSize)
    function resetSession() {
        session = -1;
        journalPage = 0;
    }
    Connections {
        target: HealthModel
        function onRecordDayChanged() {
            screen.resetSession();
        }
        function onDataChanged() {
            // A replacement list may reorder records; never silently keep a different record selected.
            screen.resetSession();
        }
    }
    function closeDropdown() {
        if (!sessions.popup.visible)
            return false;
        sessions.popup.close();
        return true;
    }
    spacing: 8
    Rectangle {
        width: screen.width
        radius: 12
        color: screen.surface
        implicitHeight: contents.implicitHeight + 20
        Column {
            id: contents
            x: 10
            y: 10
            width: Math.max(1, parent.width - 20)
            spacing: 6
            Label {
                width: contents.width
                text: qsTr("Sleep stages")
                color: screen.ink
                font.bold: true
            }
            Label {
                objectName: "sleepTimelineUnavailable"
                visible: screen.periods.length === 0
                width: contents.width
                text: screen.session === -1 ? qsTr("No reported stage timeline. Summary totals, if available, appear below.") : qsTr("This individual record has no reported stage timeline.")
                color: screen.secondary
                wrapMode: Text.Wrap
            }
            SleepGraph {
                width: contents.width
                visible: screen.graphMode && screen.periods.length > 0
                timeline: screen.timeline
                mode: screen.chartMode
                ink: screen.ink
                secondary: screen.secondary
                surface: screen.surface
                accent: screen.accent
            }
            Row {
                id: charts
                width: contents.width
                spacing: 4
                visible: screen.graphMode && screen.periods.length > 0
                Repeater {
                    model: ["Timeline", "Donut", "Stacked"]
                    ActionButton {
                        required property string modelData
                        objectName: "sleepChart" + modelData
                        text: modelData
                        width: (charts.width - 2 * charts.spacing) / 3
                        selectionControl: true
                        selected: screen.chartMode === modelData
                        ink: screen.ink
                        surface: screen.surface
                        accent: screen.accent
                        onClicked: screen.chartMode = modelData
                    }
                }
            }
            Label {
                objectName: "sleepAnalytics"
                visible: screen.periods.length > 0
                width: contents.width
                text: screen.timeline.analytics || ""
                textFormat: Text.PlainText
                color: screen.secondary
                wrapMode: Text.Wrap
            }
            Repeater {
                model: screen.timeline.totals || []
                Label {
                    required property var modelData
                    width: contents.width
                    text: modelData.label + " · " + modelData.duration
                    textFormat: Text.PlainText
                    color: screen.ink
                    wrapMode: Text.Wrap
                }
            }
        }
    }
    ComboBox {
        id: sessions
        objectName: "sleepSessionPicker"
        visible: screen.records.length > 0
        width: screen.width
        height: Math.max(48, implicitHeight)
        model: {
            const labels = [qsTr("Primary sleep")];
            for (let i = 0; i < screen.records.length; ++i) {
                const record = screen.records[i];
                labels[i + 1] = record.origin + " · " + record.schedule;
            }
            return labels;
        }
        currentIndex: screen.session + 1
        Accessible.name: qsTr("Sleep record")
        contentItem: Label {
            text: sessions.displayText
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: screen.ink
            verticalAlignment: Text.AlignVCenter
        }
        delegate: ItemDelegate {
            id: option
            required property string modelData
            required property int index
            width: sessions.width
            height: Math.max(48, implicitHeight)
            text: modelData
            highlighted: sessions.highlightedIndex === index
            contentItem: Label {
                text: option.text
                textFormat: Text.PlainText
                color: screen.ink
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
            }
        }
        onActivated: function (index) {
            screen.session = index - 1;
            screen.journalPage = 0;
        }
    }
    Label {
        visible: screen.session >= 0 && screen.session < screen.records.length
        width: screen.width
        text: visible ? screen.records[screen.session].origin + " · " + screen.records[screen.session].duration + " · " + screen.records[screen.session].schedule : ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: screen.ink
        font.bold: true
    }
    Loader {
        active: screen.visible
        visible: screen.session === -1
        width: screen.width
        sourceComponent: screen.summaryComponent
    }
    Label {
        visible: screen.periods.length > 0
        text: qsTr("Stage periods · provider local time")
        color: screen.ink
        font.bold: true
        width: screen.width
        wrapMode: Text.Wrap
    }
    Repeater {
        model: screen.visiblePeriods
        delegate: Column {
            id: period
            required property var modelData
            required property int index
            objectName: "sleepPeriod" + index
            width: screen.width
            spacing: 2
            Label {
                width: period.width
                text: period.modelData.label + " · " + period.modelData.duration
                textFormat: Text.PlainText
                color: screen.ink
                wrapMode: Text.Wrap
            }
            Label {
                width: period.width
                text: period.modelData.start + " → " + period.modelData.end
                textFormat: Text.PlainText
                color: screen.secondary
                wrapMode: Text.Wrap
                font.pixelSize: 12
            }
        }
    }
    Row {
        id: journalNav
        visible: screen.periods.length > screen.pageSize
        width: screen.width
        spacing: 6
        ActionButton {
            text: qsTr("Previous")
            width: (journalNav.width - journalNav.spacing) / 2
            enabled: screen.journalPage > 0
            ink: screen.ink
            surface: screen.surface
            accent: screen.accent
            onClicked: screen.journalPage--
        }
        ActionButton {
            text: qsTr("Next")
            width: (journalNav.width - journalNav.spacing) / 2
            enabled: (screen.journalPage + 1) * screen.pageSize < screen.periods.length
            ink: screen.ink
            surface: screen.surface
            accent: screen.accent
            onClicked: screen.journalPage++
        }
    }
}
