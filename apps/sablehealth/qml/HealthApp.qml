// SPDX-License-Identifier: Apache-2.0
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Sable.Health

Item {
    id: root
    objectName: "healthApp"
    component WidgetPickerRow: Column {
        required property ComboBox selector
    }
    property string appearance: HealthModel.appearance
    property string page: "Dashboard"
    property string returnPage: "Dashboard"
    readonly property bool dataPage: primaryPages.indexOf(page) >= 0 || page === "History"
    readonly property bool refreshAvailable: dataPage && HealthModel.readEnabled && HealthModel.connected && !HealthModel.busy
    property bool refreshArmed: false
    property bool startedAtTop: false
    property bool moveGraph: true
    property bool vitalsGraph: true
    readonly property bool rangePage: page === "Trends" || page === "History"
    readonly property bool dailyPage: dataPage && !rangePage
    readonly property string modePrefix: page === "Sleep" ? "sleep" : rangePage ? "history" : page === "Dashboard" ? "dashboard" : page === "Move" ? "move" : "vitals"
    readonly property int dashboardMode: {
        const slots = HealthModel.dashboardSlots;
        const styles = HealthModel.dashboardStyles;
        let mode = -1;
        for (let i = 0; i < slots.length; ++i) {
            if (!HealthModel.visualSupported(slots[i]))
                continue;
            if (mode === -1)
                mode = styles[i];
            else if (mode !== styles[i])
                return 2;
        }
        return mode;
    }
    readonly property int displayMode: page === "Dashboard" ? dashboardMode : page === "Sleep" ? (sleepView.graphMode ? 1 : 0) : page === "Move" ? (moveGraph ? 1 : 0) : page === "Vitals" ? (vitalsGraph ? 1 : 0) : (historyView.graphMode ? 1 : 0)
    function chooseDisplayMode(graph) {
        if (page === "Dashboard") {
            const slots = HealthModel.dashboardSlots;
            const styles = [];
            for (let i = 0; i < slots.length; ++i)
                styles.push(HealthModel.visualSupported(slots[i]) && graph ? 1 : 0);
            HealthModel.saveLayout(slots, styles);
        } else if (page === "Sleep")
            sleepView.graphMode = graph;
        else if (page === "Move")
            moveGraph = graph;
        else if (page === "Vitals")
            vitalsGraph = graph;
        else if (rangePage)
            historyView.graphMode = graph;
        scroll.contentY = 0;
    }
    function refreshView() {
        if (!refreshAvailable)
            return false;
        HealthModel.refresh();
        return true;
    }
    readonly property string pageTitle: googleClient.visible ? qsTr("Connect Google Health") : page
    property var draftWidgets: [0, 1, 3, 5]
    property var draftStyles: [1, 0, 1, 0]
    property string selectionMessage: ""
    readonly property bool dark: appearance === "Dark" || (appearance === "System" && systemColors.window.r < 0.5)
    readonly property color backgroundColor: dark ? "#000000" : "#F5F7F9"
    readonly property color surfaceColor: dark ? "#141414" : "#FFFFFF"
    readonly property color inkColor: dark ? "#FFFFFF" : "#12171C"
    readonly property color secondaryColor: dark ? "#A6A6A6" : "#515B66"
    readonly property color accentColor: dark ? "#2E9BD6" : "#1A6FA0"
    readonly property var smokeMetric: HealthModel.metricRows[0]
    readonly property var primaryPages: ["Dashboard", "Sleep", "Move", "Vitals", "Trends"]
    readonly property var detailIds: page === "Sleep" ? [2, 3, 10, 11] : page === "Move" ? [0, 6, 7, 8, 9] : page === "Vitals" ? [1, 4, 5, 11, 12, 13, 15] : []

    function openPage(name) {
        googleClient.visible = false;
        if ((name === "Sources" || name === "Settings") && primaryPages.indexOf(page) >= 0)
            returnPage = page;
        if (name !== "Sleep")
            sleepView.resetSession();
        refreshArmed = false;
        if (name === "Settings") {
            const saved = HealthModel.dashboardSlots;
            draftWidgets = [saved[0], saved[1], saved[2], saved[3]];
            const styles = HealthModel.dashboardStyles;
            draftStyles = [styles[0], styles[1], styles[2], styles[3]];
            selectionMessage = "";
        }
        const nextRange = name === "Trends" || name === "History";
        if (rangePage && !nextRange)
            HealthModel.closeHistory();
        if (name === "Trends" && HealthModel.rangeDayOffset !== 0) {
            HealthModel.closeHistory();
            HealthModel.rangeDayOffset = 0;
        }
        if (nextRange)
            HealthModel.openHistory();
        page = name;
        scroll.contentY = 0;
    }

    function selectWidget(slot, id) {
        const next = draftWidgets.slice();
        next[slot] = id;
        draftWidgets = next;
        const styles = draftStyles.slice();
        styles[slot] = 0;
        draftStyles = styles;
        selectionMessage = "";
    }

    function chooseStyle(slot, style) {
        const next = draftStyles.slice();
        next[slot] = style;
        draftStyles = next;
        selectionMessage = "";
    }

    function moveWidget(slot, direction) {
        const other = slot + direction;
        if (other < 0 || other >= 4)
            return;
        const widgets = draftWidgets.slice(), styles = draftStyles.slice();
        const id = widgets[slot], style = styles[slot];
        widgets[slot] = widgets[other];
        styles[slot] = styles[other];
        widgets[other] = id;
        styles[other] = style;
        draftWidgets = widgets;
        draftStyles = styles;
        selectionMessage = "";
    }

    function openGoogleClient() {
        googleClient.visible = true;
        clientPath.forceActiveFocus(Qt.TabFocusReason);
    }

    function handleBack() {
        if (googleClient.visible) {
            googleClient.visible = false;
            return true;
        }
        if (disconnectDialog.visible) {
            disconnectDialog.close();
            return true;
        }
        if (historyView.closeDropdown() || sleepView.closeDropdown())
            return true;
        if (stepGoalPicker.popup.visible) {
            stepGoalPicker.popup.close();
            return true;
        }
        for (let i = 0; i < widgetPickers.count; ++i) {
            const row = widgetPickers.itemAt(i) as WidgetPickerRow;
            const picker = row ? row.selector : null;
            if (picker && picker.popup.visible) {
                picker.popup.close();
                return true;
            }
        }
        if (page === "History") {
            openPage("Trends");
            return true;
        }
        if (page === "Help" || page === "Methods") {
            page = "Settings";
            scroll.contentY = 0;
            return true;
        }
        if (page === "Sources" || page === "Settings") {
            openPage(returnPage);
            return true;
        }
        if (page === "Dashboard")
            return false;
        openPage("Dashboard");
        return true;
    }

    function revealFocusedControl(control) {
        if (!control)
            return;
        let ancestor = control.parent;
        while (ancestor && ancestor !== scroll.contentItem)
            ancestor = ancestor.parent;
        if (!ancestor)
            return;
        const top = control.mapToItem(scroll.contentItem, 0, 0).y;
        const bottom = top + control.height;
        if (top < scroll.contentY)
            scroll.contentY = Math.max(0, top);
        else if (bottom > scroll.contentY + scroll.height)
            scroll.contentY = Math.max(0, Math.min(bottom - scroll.height, scroll.contentHeight - scroll.height));
    }

    // Navigation smoke check only; never authorizes or creates readings.
    function smokeStep(step) {
        const pages = ["Dashboard", "Dashboard", "Sleep", "Move", "Vitals", "Trends", "Sources", "Settings", "History", "Help", "Methods"];
        if (step < 0 || step >= pages.length)
            return false;
        openPage(pages[step]);
        if (step === 6) {
            openGoogleClient();
            const ok = googleClient.visible && clientPath.text.length > 0;
            googleClient.visible = false;
            return ok;
        }
        return page === pages[step];
    }

    function connectAccount() {
        if (HealthModel.stagedLive || HealthModel.remembered)
            HealthModel.reconnect();
        else if (HealthModel.clientAvailable)
            HealthModel.connectGooglePath(HealthModel.defaultGoogleClientPath);
        else
            openGoogleClient();
    }

    SystemPalette {
        id: systemColors
    }

    Rectangle {
        anchors.fill: parent
        color: root.backgroundColor
    }

    Shortcut {
        sequences: ["Back", "Alt+Left", "Escape"]
        context: Qt.ApplicationShortcut
        autoRepeat: false
        onActivated: root.handleBack()
    }

    Shortcut {
        sequence: "R"
        context: Qt.ApplicationShortcut
        enabled: root.refreshAvailable
        autoRepeat: false
        onActivated: root.refreshView()
    }

    Dialog {
        id: disconnectDialog
        objectName: "disconnectDialog"
        anchors.centerIn: parent
        width: Math.min(root.width - 24, 360)
        modal: true
        title: qsTr("Disconnect Google Health?")
        standardButtons: Dialog.Ok | Dialog.Cancel
        // Qt Basic Dialog's default implicitHeight binds back through its
        // header/footer and content layout even while hidden. Supply an
        // independent preferred height, and fit it to the viewport.
        implicitHeight: 220
        height: Math.min(implicitHeight, Math.max(1, root.height - 24))
        // The dialog still owns the label's width and measures wrapped text.
        contentHeight: disconnectDialog.contentItem ? disconnectDialog.contentItem.implicitHeight : 0
        contentItem: Label {
            objectName: "disconnectMessage"
            text: qsTr("Forget this connection and clear displayed health records. A new approval may be required.")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: root.inkColor
        }
        onAccepted: HealthModel.clearSession()
    }

    // The viewport supplies width; content supplies height. Do not feed the
    // scroll content's implicit size back into a vertically filling layout.
    Item {
        id: frame
        anchors.fill: parent
        anchors.margins: 8

        Row {
            id: header
            width: frame.width
            spacing: 7
            Label {
                text: qsTr("Sable Health")
                width: Math.max(1, header.width - sourcesButton.width - settingsButton.width - 2 * header.spacing)
                height: Math.max(48, implicitHeight)
                verticalAlignment: Text.AlignVCenter
                color: root.inkColor
                font.pixelSize: 21
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
            }
            ActionButton {
                id: sourcesButton
                objectName: "sourcesButton"
                text: qsTr("Sources")
                ink: root.inkColor
                surface: root.surfaceColor
                accent: root.accentColor
                selected: root.page === "Sources"
                onClicked: root.openPage("Sources")
            }
            ActionButton {
                id: settingsButton
                objectName: "settingsButton"
                text: qsTr("Settings")
                ink: root.inkColor
                surface: root.surfaceColor
                accent: root.accentColor
                selected: root.page === "Settings"
                onClicked: root.openPage("Settings")
            }
        }

        Label {
            id: status
            objectName: "connectionStatus"
            anchors.top: header.bottom
            anchors.topMargin: 7
            width: frame.width
            text: root.rangePage ? HealthModel.rangeStatus : HealthModel.sessionStatus
            color: root.secondaryColor
            font.bold: root.page === "Sources"
            wrapMode: Text.WordWrap
            Accessible.description: text
        }

        Flickable {
            id: scroll
            objectName: "pageScroll"
            anchors.top: status.bottom
            anchors.topMargin: 7
            anchors.bottom: navigation.top
            anchors.bottomMargin: 7
            width: frame.width
            contentWidth: width
            contentHeight: Math.max(pageBody.implicitHeight, height + (root.dataPage ? 1 : 0))
            clip: true
            boundsBehavior: root.dataPage ? Flickable.DragOverBounds : Flickable.StopAtBounds
            flickableDirection: Flickable.VerticalFlick
            onDraggingChanged: {
                if (dragging) {
                    root.startedAtTop = atYBeginning || verticalOvershoot < 0;
                    root.refreshArmed = false;
                } else {
                    if (root.refreshArmed && root.startedAtTop)
                        root.refreshView();
                    root.refreshArmed = false;
                    root.startedAtTop = false;
                }
            }
            onVerticalOvershootChanged: {
                if (dragging && root.startedAtTop)
                    root.refreshArmed = verticalOvershoot <= -48 && root.refreshAvailable;
            }
            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
            }

            Column {
                id: pageBody
                width: scroll.width
                spacing: 8

                Row {
                    id: pageHeading
                    width: pageBody.width
                    spacing: 6
                    Label {
                        id: heading
                        width: Math.max(1, pageHeading.width - (presentation.visible ? presentation.width + pageHeading.spacing : 0))
                        height: Math.max(implicitHeight, presentation.visible ? presentation.height : 0)
                        verticalAlignment: Text.AlignVCenter
                        text: root.page
                        font.pixelSize: 19
                        font.bold: true
                        color: root.inkColor
                        wrapMode: Text.Wrap
                    }
                    Row {
                        id: presentation
                        objectName: "presentationToolbar"
                        visible: root.dataPage
                        spacing: 3
                        width: implicitWidth
                        ActionButton {
                            objectName: root.modePrefix + "GraphMode"
                            text: qsTr("Graph")
                            width: Math.max(58, implicitWidth)
                            topInset: 5
                            bottomInset: 5
                            padding: 5
                            enabled: root.page !== "Dashboard" || root.dashboardMode >= 0
                            selectionControl: true
                            selected: root.displayMode === 1
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            onClicked: root.chooseDisplayMode(true)
                        }
                        ActionButton {
                            objectName: root.modePrefix + "TextMode"
                            text: qsTr("Text")
                            width: Math.max(58, implicitWidth)
                            topInset: 5
                            bottomInset: 5
                            padding: 5
                            enabled: root.page !== "Dashboard" || root.dashboardMode >= 0
                            selectionControl: true
                            selected: root.displayMode === 0
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            onClicked: root.chooseDisplayMode(false)
                        }
                    }
                }
                Label {
                    visible: root.page === "Dashboard" && (HealthModel.preferencesStatus.length > 0 || root.dashboardMode === -1 || root.dashboardMode === 2)
                    width: pageBody.width
                    text: HealthModel.preferencesStatus.length > 0 ? HealthModel.preferencesStatus : root.dashboardMode === -1 ? qsTr("No graph-capable widget selected") : qsTr("Mixed widget styles")
                    color: root.secondaryColor
                    wrapMode: Text.Wrap
                }

                Label {
                    objectName: "refreshHint"
                    visible: root.dataPage && (HealthModel.busy || root.refreshArmed || !HealthModel.readEnabled || !HealthModel.sessionActive)
                    width: pageBody.width
                    text: HealthModel.busy ? qsTr("Refreshing…") : root.refreshArmed ? qsTr("Release to refresh") : !HealthModel.readEnabled ? qsTr("Diagnostic · Continue in Sources") : !HealthModel.connected ? qsTr("Connect in Sources") : qsTr("Pull down to refresh · R")
                    color: root.secondaryColor
                    wrapMode: Text.Wrap
                }
                Rectangle {
                    objectName: "connectionWelcome"
                    visible: root.page === "Dashboard" && !HealthModel.sessionActive
                    width: pageBody.width
                    radius: 12
                    color: root.surfaceColor
                    implicitHeight: welcomeColumn.implicitHeight + 24
                    Column {
                        id: welcomeColumn
                        x: 12
                        y: 12
                        width: parent.width - 24
                        spacing: 10
                        Label {
                            width: parent.width
                            text: HealthModel.busy ? qsTr("Loading your Google Health records") : qsTr("Your health, in one place")
                            font.pixelSize: 20
                            font.bold: true
                            color: root.inkColor
                            wrapMode: Text.WordWrap
                        }
                        Label {
                            width: parent.width
                            text: qsTr("Activity, sleep and heart metrics from Google Health. One approval connects this phone; records stay live and sources stay visible.")
                            color: root.secondaryColor
                            wrapMode: Text.WordWrap
                        }
                        ActionButton {
                            objectName: "welcomeConnect"
                            visible: !HealthModel.connected
                            enabled: !HealthModel.busy
                            text: qsTr("Open Sources")
                            ink: root.inkColor
                            surface: root.backgroundColor
                            accent: root.accentColor
                            onClicked: root.openPage("Sources")
                        }
                    }
                }

                Flow {
                    id: dashboard
                    objectName: "dashboardCards"
                    visible: root.page === "Dashboard"
                    width: pageBody.width
                    readonly property bool twoColumns: width >= 320 && heading.font.pixelSize <= 20
                    spacing: 8
                    Repeater {
                        model: HealthModel.dashboardSlots
                        delegate: MetricCard {
                            required property int index
                            required property var modelData
                            metricId: modelData
                            showGraph: HealthModel.dashboardStyles[index] === 1
                            ink: root.inkColor
                            secondary: root.secondaryColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            width: dashboard.twoColumns && index < 2 ? Math.floor((dashboard.width - dashboard.spacing) / 2) : dashboard.width
                        }
                    }
                }

                HistoryScreen {
                    id: historyView
                    visible: root.rangePage
                    allowEarlierDates: root.page === "History"
                    onExploreEarlier: root.openPage("History")
                    width: pageBody.width
                    ink: root.inkColor
                    secondary: root.secondaryColor
                    surface: root.surfaceColor
                    accent: root.accentColor
                }
                Label {
                    objectName: "methodsText"
                    visible: root.page === "Methods"
                    width: pageBody.width
                    text: qsTr("Google Health is the only source. Daily totals may combine sources; individual record origins are provider-reported.\n\nSleep uses the wake date. Stage charts use reported start/end instants; labels use provider local time. Gaps are not inferred; totals alone are not a timeline. Separate sleep records are never added together.\n\nSteps, distance (US miles), and heart readings retain the provider’s daily metrics. Skin temperature is night minus provider baseline, not body temperature. Missing readings stay missing; previous retained readings are marked. Health records are not cached offline.\n\nObserved-day summaries use at least two completed days for steps, sleep duration, active minutes, distance and exercise count. Current, stale, estimated, missing, ambiguous and failed days are excluded. Vitals and energy summaries are withheld without compatible measurement methods. Daily records may combine sources; these are descriptions, not personal baselines. Sleep stage coverage uses elapsed session time; reported asleep/session requires fully classified chronology and is not in-bed efficiency.")
                    wrapMode: Text.Wrap
                    color: root.inkColor
                }
                Label {
                    objectName: "helpText"
                    visible: root.page === "Help"
                    width: pageBody.width
                    text: qsTr("Connect Google Health in Sources. Pull down or press R on a data screen to refresh; Sync now is also available in Sources. Daily screens show the current day; use Trends for 7, 30 or 90 days and Explore earlier dates for older records.\n\nUse Tab or arrow navigation to move focus, and Enter/Space to activate a control. Back closes a dropdown first, then returns to the previous screen.\n\nYour Google connection is kept in the system keyring. Approve once, then reopen the app to refresh your live records automatically. Google can require a new approval after access expires or is revoked. Disconnect forgets this connection. Health records are not saved offline.\n\nMissing readings stay missing. Google-reported platform names do not independently identify a wearable. Sable Health is a wellness viewer, not medical advice.")
                    wrapMode: Text.Wrap
                    color: root.inkColor
                }
                Component {
                    id: detailMetrics
                    Flow {
                        id: details
                        objectName: "detailCards"
                        width: pageBody.width
                        readonly property bool twoColumns: width >= 320 && heading.font.pixelSize <= 20
                        spacing: 8
                        Repeater {
                            model: root.detailIds
                            delegate: MetricCard {
                                required property var modelData
                                metricId: modelData
                                showGraph: root.page === "Sleep" ? sleepView.graphMode && !sleepView.periods.length : root.page === "Move" ? root.moveGraph : root.page === "Vitals" && root.vitalsGraph
                                ink: root.inkColor
                                secondary: root.secondaryColor
                                surface: root.surfaceColor
                                accent: root.accentColor
                                width: details.twoColumns ? Math.floor((details.width - details.spacing) / 2) : details.width
                            }
                        }
                    }
                }

                SleepScreen {
                    id: sleepView
                    visible: root.page === "Sleep"
                    width: pageBody.width
                    summaryComponent: detailMetrics
                    ink: root.inkColor
                    secondary: root.secondaryColor
                    surface: root.surfaceColor
                    accent: root.accentColor
                }
                HistoryChart {
                    objectName: "stepsHistory"
                    visible: root.page === "Move"
                    series: 0
                    showGraph: root.moveGraph
                    accent: root.accentColor
                    surface: root.surfaceColor
                    ink: root.inkColor
                    secondary: root.secondaryColor
                    width: pageBody.width
                }

                HistoryChart {
                    objectName: "restingHistory"
                    visible: root.page === "Vitals"
                    series: 1
                    showGraph: root.vitalsGraph
                    accent: root.accentColor
                    surface: root.surfaceColor
                    ink: root.inkColor
                    secondary: root.secondaryColor
                    width: pageBody.width
                }

                Loader {
                    active: root.page === "Move" || root.page === "Vitals"
                    visible: active
                    width: pageBody.width
                    sourceComponent: detailMetrics
                }

                Rectangle {
                    visible: root.page === "Sources"
                    width: pageBody.width
                    color: root.surfaceColor
                    radius: 12
                    implicitHeight: sourceColumn.implicitHeight + 24
                    Column {
                        id: sourceColumn
                        x: 12
                        y: 12
                        width: Math.max(0, parent.width - 24)
                        spacing: 6
                        Label {
                            text: qsTr("Google Health")
                            color: root.inkColor
                            font.bold: true
                        }
                        Label {
                            width: sourceColumn.width
                            text: qsTr("Read-only · Google Health only. Origins may be reported per record. Refreshes while open; no device pairing.")
                            color: root.secondaryColor
                            wrapMode: Text.WordWrap
                        }
                        Label {
                            width: sourceColumn.width
                            text: HealthModel.stagedLive ? qsTr("Diagnostic mode: restore the saved account, then start sync explicitly. No automatic read before approval.") : qsTr("Connection is remembered in the system keyring; records refresh when you reopen the app.")
                            color: root.secondaryColor
                            wrapMode: Text.WordWrap
                        }
                        Label {
                            width: parent.width
                            text: qsTr("Record date: ") + HealthModel.recordDate + qsTr(" · Sleep uses its wake date. Today's activity is still in progress.")
                            color: root.secondaryColor
                            wrapMode: Text.WordWrap
                        }
                        ActionButton {
                            id: connectGoogleButton
                            objectName: "connectGoogleButton"
                            visible: !HealthModel.connected && !googleClient.visible
                            text: HealthModel.busy ? qsTr("Connecting…") : HealthModel.stagedLive ? qsTr("Restore saved account") : HealthModel.remembered ? qsTr("Retry connection") : qsTr("Connect Google Health")
                            enabled: !HealthModel.busy
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            onClicked: root.connectAccount()
                        }
                        Column {
                            id: googleClient
                            objectName: "googleClientPanel"
                            visible: false
                            width: sourceColumn.width
                            spacing: 6
                            Label {
                                text: qsTr("Google Desktop client file")
                                color: root.inkColor
                            }
                            TextField {
                                id: clientPath
                                objectName: "googleClientPath"
                                width: parent.width
                                implicitHeight: 48
                                text: HealthModel.defaultGoogleClientPath
                                maximumLength: 4096
                                selectByMouse: true
                                Accessible.name: qsTr("Google Desktop client file path")
                            }
                            Label {
                                width: parent.width
                                text: qsTr("Use the saved client file or enter its full path. Continue opens Google sign-in in your browser.")
                                color: root.secondaryColor
                                wrapMode: Text.WordWrap
                            }
                            Row {
                                width: parent.width
                                spacing: 6
                                ActionButton {
                                    objectName: "continueGoogleButton"
                                    width: Math.max(48, (parent.width - parent.spacing) / 2)
                                    text: qsTr("Continue to Google")
                                    enabled: clientPath.text.length > 0 && !HealthModel.busy
                                    ink: root.inkColor
                                    surface: root.surfaceColor
                                    accent: root.accentColor
                                    onClicked: {
                                        googleClient.visible = false;
                                        HealthModel.connectGooglePath(clientPath.text);
                                    }
                                }
                                ActionButton {
                                    objectName: "cancelGoogleButton"
                                    width: Math.max(48, (parent.width - parent.spacing) / 2)
                                    text: qsTr("Cancel")
                                    ink: root.inkColor
                                    surface: root.surfaceColor
                                    accent: root.accentColor
                                    onClicked: {
                                        googleClient.visible = false;
                                        connectGoogleButton.forceActiveFocus(Qt.TabFocusReason);
                                    }
                                }
                            }
                        }
                        ActionButton {
                            visible: HealthModel.connected
                            objectName: "syncNowButton"
                            width: Math.min(sourceColumn.width, 160)
                            text: HealthModel.busy ? qsTr("Syncing…") : !HealthModel.readEnabled ? qsTr("Start sync") : qsTr("Sync now")
                            enabled: !HealthModel.busy
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            onClicked: {
                                if (HealthModel.readEnabled)
                                    HealthModel.refresh();
                                else
                                    HealthModel.startStagedSync();
                            }
                        }
                        ActionButton {
                            visible: !HealthModel.stagedLive && (HealthModel.connected || HealthModel.remembered || HealthModel.sessionActive || HealthModel.busy)
                            objectName: "disconnectButton"
                            width: Math.min(sourceColumn.width, 160)
                            text: qsTr("Disconnect")
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            onClicked: disconnectDialog.open()
                        }
                        Label {
                            objectName: "syncCoverage"
                            visible: HealthModel.sessionActive
                            width: sourceColumn.width
                            text: HealthModel.syncCoverage
                            color: root.secondaryColor
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                        }
                        Label {
                            objectName: "syncIssues"
                            visible: HealthModel.sessionActive && text.length > 0
                            width: sourceColumn.width
                            text: HealthModel.syncIssues
                            textFormat: Text.PlainText
                            wrapMode: Text.Wrap
                            color: root.secondaryColor
                        }
                        Label {
                            visible: HealthModel.sessionActive
                            text: qsTr("Google-reported record origins")
                            width: parent.width
                            wrapMode: Text.WordWrap
                            font.bold: true
                            color: root.inkColor
                        }
                        Label {
                            objectName: "sourceNote"
                            visible: HealthModel.sessionActive
                            text: HealthModel.sourceNote
                            textFormat: Text.PlainText
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: root.secondaryColor
                        }
                        Repeater {
                            model: root.page === "Sources" ? HealthModel.sourceOrigins : []
                            delegate: OriginCard {
                                required property var modelData
                                required property int index
                                objectName: "originGroup" + index
                                width: sourceColumn.width
                                title: modelData.label
                                detail: modelData.detail
                                note: qsTr("%1 records").arg(modelData.records)
                                ink: root.inkColor
                                secondary: root.secondaryColor
                                surface: root.backgroundColor
                            }
                        }
                        Label {
                            visible: HealthModel.sessionActive
                            text: qsTr("Names are reported by Google. Record counts are not device counts. Combined summaries may not identify a device.")
                            width: parent.width
                            wrapMode: Text.WordWrap
                            color: root.secondaryColor
                        }
                    }
                }

                Column {
                    id: sleepOrigins
                    visible: root.page === "Sleep" && HealthModel.sessionActive
                    width: pageBody.width
                    spacing: 7
                    Label {
                        text: qsTr("Sleep records by origin")
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: root.inkColor
                        font.bold: true
                    }
                    Label {
                        objectName: "sleepOriginNote"
                        text: HealthModel.sourceSleepNote
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: root.secondaryColor
                    }
                    Repeater {
                        model: sleepOrigins.visible ? HealthModel.sourceSleepRecords : []
                        delegate: OriginCard {
                            required property var modelData
                            required property int index
                            objectName: "sleepOrigin" + index
                            width: sleepOrigins.width
                            title: modelData.origin
                            detail: modelData.duration + " · " + modelData.schedule
                            note: modelData.selected ? qsTr("Primary shown above") : qsTr("Individual record")
                            ink: root.inkColor
                            secondary: root.secondaryColor
                            surface: root.surfaceColor
                        }
                    }
                }

                Column {
                    id: settings
                    visible: root.page === "Settings"
                    width: pageBody.width
                    spacing: 7
                    Label {
                        text: qsTr("Appearance")
                        color: root.inkColor
                        font.bold: true
                    }
                    Row {
                        id: appearanceRow
                        width: settings.width
                        spacing: 5
                        Repeater {
                            model: ["System", "Light", "Dark"]
                            delegate: ActionButton {
                                required property string modelData
                                text: modelData
                                ink: root.inkColor
                                surface: root.surfaceColor
                                accent: root.accentColor
                                selected: root.appearance === modelData
                                width: Math.floor((appearanceRow.width - 2 * appearanceRow.spacing) / 3)
                                onClicked: HealthModel.appearance = modelData
                            }
                        }
                    }

                    Label {
                        text: qsTr("Daily step goal")
                        color: root.inkColor
                        font.bold: true
                    }
                    ComboBox {
                        id: stepGoalPicker
                        objectName: "stepGoalPicker"
                        width: settings.width
                        height: Math.max(48, implicitHeight)
                        property var goals: [0, 2000, 4000, 6000, 8000, 10000, 12000, 15000]
                        model: goals.map(goal => goal === 0 ? qsTr("No goal") : String(goal))
                        currentIndex: goals.indexOf(HealthModel.stepGoal)
                        Accessible.name: qsTr("Daily step goal")
                        onActivated: function (index) {
                            HealthModel.stepGoal = goals[index];
                        }
                    }
                    Label {
                        text: qsTr("Customize Dashboard widgets")
                        color: root.inkColor
                        font.bold: true
                        width: settings.width
                        wrapMode: Text.WordWrap
                    }
                    Repeater {
                        id: widgetPickers
                        model: 4
                        delegate: WidgetPickerRow {
                            id: slot
                            required property int index
                            selector: picker
                            width: settings.width
                            spacing: 5
                            Row {
                                id: choice
                                width: slot.width
                                spacing: 4
                                ComboBox {
                                    id: picker
                                    objectName: "dashboardPicker" + slot.index
                                    width: Math.max(48, choice.width - 104)
                                    height: Math.max(48, implicitHeight)
                                    model: HealthModel.catalog
                                    currentIndex: root.draftWidgets[slot.index]
                                    Accessible.name: qsTr("Dashboard slot %1").arg(slot.index + 1)
                                    onActivated: function (id) {
                                        root.selectWidget(slot.index, id);
                                    }
                                }
                                ActionButton {
                                    objectName: "moveWidgetUp" + slot.index
                                    text: "↑"
                                    width: 48
                                    enabled: slot.index > 0
                                    Accessible.name: qsTr("Move slot %1 up").arg(slot.index + 1)
                                    ink: root.inkColor
                                    surface: root.surfaceColor
                                    accent: root.accentColor
                                    onClicked: root.moveWidget(slot.index, -1)
                                }
                                ActionButton {
                                    objectName: "moveWidgetDown" + slot.index
                                    text: "↓"
                                    width: 48
                                    enabled: slot.index < 3
                                    Accessible.name: qsTr("Move slot %1 down").arg(slot.index + 1)
                                    ink: root.inkColor
                                    surface: root.surfaceColor
                                    accent: root.accentColor
                                    onClicked: root.moveWidget(slot.index, 1)
                                }
                            }
                            Label {
                                width: slot.width
                                text: HealthModel.catalog[root.draftWidgets[slot.index]] + " · " + HealthModel.widgetAvailability(root.draftWidgets[slot.index])
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                color: root.secondaryColor
                            }
                            Row {
                                visible: HealthModel.visualSupported(root.draftWidgets[slot.index])
                                spacing: 5
                                ActionButton {
                                    objectName: "widgetText" + slot.index
                                    text: qsTr("Text")
                                    selected: root.draftStyles[slot.index] === 0
                                    ink: root.inkColor
                                    surface: root.surfaceColor
                                    accent: root.accentColor
                                    onClicked: root.chooseStyle(slot.index, 0)
                                }
                                ActionButton {
                                    objectName: "widgetVisual" + slot.index
                                    text: qsTr("Graph")
                                    selected: root.draftStyles[slot.index] === 1
                                    ink: root.inkColor
                                    surface: root.surfaceColor
                                    accent: root.accentColor
                                    onClicked: root.chooseStyle(slot.index, 1)
                                }
                            }
                        }
                    }
                    Label {
                        visible: root.selectionMessage.length > 0
                        width: settings.width
                        text: root.selectionMessage
                        color: root.inkColor
                        wrapMode: Text.WordWrap
                    }
                    Row {
                        id: saveRow
                        width: settings.width
                        spacing: 5
                        ActionButton {
                            text: qsTr("Defaults")
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            width: Math.floor((saveRow.width - 2 * saveRow.spacing) / 3)
                            onClicked: {
                                root.draftWidgets = [0, 1, 3, 5];
                                root.draftStyles = [1, 0, 1, 0];
                                root.selectionMessage = "";
                            }
                        }
                        ActionButton {
                            text: qsTr("Cancel")
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            width: Math.floor((saveRow.width - 2 * saveRow.spacing) / 3)
                            onClicked: root.openPage(root.returnPage)
                        }
                        ActionButton {
                            text: qsTr("Save")
                            objectName: "saveButton"
                            ink: root.inkColor
                            surface: root.surfaceColor
                            accent: root.accentColor
                            selected: true
                            width: Math.floor((saveRow.width - 2 * saveRow.spacing) / 3)
                            onClicked: {
                                if (HealthModel.saveLayout(root.draftWidgets, root.draftStyles))
                                    root.openPage("Dashboard");
                                else
                                    root.selectionMessage = HealthModel.preferencesStatus;
                            }
                        }
                    }
                    Label {
                        width: settings.width
                        text: HealthModel.preferencesStatus.length ? HealthModel.preferencesStatus : qsTr("US units · Your theme and dashboard layout are saved. The system keyring remembers your Google connection. Health records are reloaded live, with no offline cache.")
                        color: root.secondaryColor
                        wrapMode: Text.WordWrap
                    }
                    ActionButton {
                        objectName: "methodsButton"
                        text: qsTr("Methods & Sources")
                        ink: root.inkColor
                        surface: root.surfaceColor
                        accent: root.accentColor
                        onClicked: {
                            root.page = "Methods";
                            scroll.contentY = 0;
                        }
                    }
                    ActionButton {
                        objectName: "helpButton"
                        text: qsTr("Help")
                        ink: root.inkColor
                        surface: root.surfaceColor
                        accent: root.accentColor
                        onClicked: root.openPage("Help")
                    }
                }
            }
        }

        Flickable {
            id: navigation
            anchors.bottom: parent.bottom
            width: frame.width
            height: navRow.implicitHeight
            contentWidth: navRow.width
            contentHeight: height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Row {
                id: navRow
                width: Math.max(navigation.width, 5 * 48 + 4 * spacing)
                spacing: 3
                Repeater {
                    model: root.primaryPages
                    delegate: ActionButton {
                        required property string modelData
                        text: modelData
                        ink: root.inkColor
                        surface: root.surfaceColor
                        accent: root.accentColor
                        selected: root.page === modelData
                        width: (navRow.width - 4 * navRow.spacing) / 5
                        onClicked: root.openPage(modelData)
                    }
                }
            }
        }
    }
}
