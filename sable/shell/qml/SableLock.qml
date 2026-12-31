pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import Sailfish.Silica 1.0 as Silica
import "../core/Agenda.js" as Agenda
import "../core/Clock.js" as Clock

// The lock screen: the time and the date, what is next today, and a count for
// each app with something new. A count opens to its messages. Lies over
// Marathon's MarathonLockScreen, which hosts it and keeps the unlocking.
Item {
    id: root

    // The MarathonLockScreen around this.
    required property var lock
    readonly property bool square: Constants.isSquareScreen
    readonly property real margin: SableLook.dp(24)
    readonly property bool peeking: lock.expandedApp !== ""
    readonly property bool showsNew: SettingsManagerCpp.showNotificationsOnLockScreen
    // Today's next event, or null.
    property var next: null
    // Re-read when the date string turns over at midnight.
    readonly property date today: SystemStatusStore.dateString ? new Date() : new Date()

    function refreshNext() {
        let events = SettingsManagerCpp.get("calendar/events", []);
        if (typeof events === "string") {
            try {
                events = JSON.parse(events);
            } catch (e) {
                events = [];
            }
        }
        const now = new Date();
        const time = Agenda.pad(now.getHours()) + ":" + Agenda.pad(now.getMinutes());
        next = Agenda.forDay(events.concat(CalendarEventsClient.events), now).find(e => !e.allDay && (e.endTime || e.time || "") >= time) || null;
    }

    // "14:00" as the clock writes it.
    function clockTime(text) {
        const parts = text.split(":").map(Number);
        return Clock.format(new Date(2000, 0, 1, parts[0], parts[1] || 0), SettingsManagerCpp.timeFormat);
    }

    function glyphFor(appId, icon) {
        return icon === "phone-x" ? icon : SableLook.glyph(appId);
    }

    // Who a notification is from: the app's name, or what a sender without
    // an app calls itself ("org.example.Sync" is Sync).
    function nameOf(appId) {
        return AppModel.findById(appId)?.name || appId.split(".").pop();
    }

    onVisibleChanged: {
        if (visible) {
            refreshNext();
            CalendarEventsClient.refresh();
        }
    }
    Component.onCompleted: refreshNext()

    Connections {
        target: CalendarEventsClient
        function onEventsChanged() {
            root.refreshNext();
        }
    }
    Connections {
        target: SystemStatusStore
        function onTimeStringChanged() {
            if (root.visible)
                root.refreshNext();
        }
    }

    component Label: Text {
        color: SableLook.ink
        font.family: Silica.Theme.fontFamily
        font.pixelSize: SableLook.dp(16)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        maximumLineCount: 1
    }

    component FootButton: MouseArea {
        id: footButton

        property string iconName
        property string name
        property bool lit: false

        // The name beside the icon.
        property bool labelled: false

        width: labelled ? footIcon.width + SableLook.dp(40) + footText.implicitWidth : SableLook.dp(52)
        height: parent.height
        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.onPressAction: footButton.clicked(null)

        GlyphIcon {
            id: footIcon

            x: footButton.labelled ? SableLook.dp(16) : (parent.width - width) / 2
            anchors.verticalCenter: parent.verticalCenter
            name: footButton.iconName
            size: SableLook.dp(footButton.labelled ? 20 : 26)
            color: footButton.pressed || footButton.lit ? SableLook.accent : SableLook.ink
        }
        Label {
            id: footText

            anchors.left: footIcon.right
            anchors.leftMargin: SableLook.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            text: footButton.name
            color: footIcon.color
            font.pixelSize: SableLook.dp(15)
            visible: footButton.labelled
        }
    }

    // One app's icon and how many are new.
    component Count: MouseArea {
        id: count

        required property int stackIndex
        required property int stackSize
        required property string appId
        required property string icon
        readonly property string glyph: root.glyphFor(appId, icon)
        // Neither a line icon nor one of its own: a bell stands for it.
        readonly property bool plain: glyph === "" && !AppModel.findById(appId)?.icon

        Accessible.role: Accessible.Button
        Accessible.name: root.nameOf(appId) + ", " + qsTr("%n new", "", stackSize)
        Accessible.onPressAction: count.clicked(null)
        onClicked: {
            HapticManager.light();
            root.lock.engaged();
            root.lock.openStack(count.appId);
        }
    }

    // The icon of the app a count is for.
    component CountIcon: Item {
        id: countIcon

        required property Count count
        property color color: SableLook.ink

        height: width

        GlyphIcon {
            name: countIcon.count.glyph || "bell"
            size: countIcon.width
            color: countIcon.color
            visible: countIcon.count.glyph !== "" || countIcon.count.plain
        }
        MAppIcon {
            size: countIcon.width
            source: visible ? AppModel.findById(countIcon.count.appId).icon : ""
            visible: countIcon.count.glyph === "" && !countIcon.count.plain
        }
    }

    Item {
        id: clockBlock

        x: root.margin
        y: SableLook.dp(root.square ? 4 : 56)
        width: parent.width - 2 * x
        height: root.peeking ? clock.height : date.y + date.height

        Label {
            id: clock

            objectName: "sableLockClock"
            width: root.peeking ? implicitWidth : parent.width
            text: SystemStatusStore.timeString
            horizontalAlignment: root.square ? Text.AlignLeft : Text.AlignHCenter
            fontSizeMode: Text.HorizontalFit
            font.pixelSize: SableLook.dp(root.peeking ? 52 : root.square ? 84 : 104)
            font.weight: Font.ExtraLight
            font.letterSpacing: -SableLook.dp(2)
            // Figures of one width, so the clock never shifts.
            font.features: ({
                    "tnum": 1
                })
            lineHeight: 0.9
            elide: Text.ElideNone
        }
        Label {
            id: date

            objectName: "sableLockDate"
            // Beside the clock over the messages, under it otherwise.
            x: root.peeking ? clock.width + SableLook.dp(16) : 0
            y: root.peeking ? clock.baselineOffset - baselineOffset : clock.height
            width: parent.width - x
            //: Qt date format pattern: weekday, month and day on the lock screen, e.g. Tuesday, December 22
            text: Qt.formatDate(root.today, qsTr("dddd, MMMM d"))
            horizontalAlignment: root.square || root.peeking ? Text.AlignLeft : Text.AlignHCenter
            color: root.peeking ? SableLook.muted : SableLook.ink
            font.pixelSize: SableLook.dp(root.peeking ? 16 : 18)
            font.weight: Font.Light
        }
    }

    // What plays, or else what is next.
    Item {
        id: under

        anchors.top: clockBlock.bottom
        anchors.topMargin: SableLook.dp(root.square ? 12 : 40)
        x: root.margin
        width: parent.width - 2 * x
        height: Math.max(player.visible ? player.height : 0, nextRow.visible ? nextRow.height : 0)
        visible: !root.peeking

        MediaPlaybackManager {
            id: player

            objectName: "sableLockMedia"
            width: parent.width
            visible: hasMedia
            onUsed: root.lock.engaged()
        }

        Item {
            id: nextRow

            objectName: "sableLockNext"
            width: parent.width
            height: SableLook.dp(52)
            visible: root.next !== null && !player.hasMedia

            Rectangle {
                width: parent.width
                height: SableLook.hairline
                color: SableLook.line
            }
            GlyphIcon {
                id: nextGlyph

                anchors.verticalCenter: nextTexts.verticalCenter
                name: "calendar-dots"
                size: SableLook.dp(22)
                color: SableLook.accent
            }
            Column {
                id: nextTexts

                anchors.left: nextGlyph.right
                anchors.leftMargin: SableLook.dp(12)
                anchors.right: parent.right
                anchors.bottom: parent.bottom

                Label {
                    width: parent.width
                    text: root.next?.title || qsTr("Event")
                }
                Label {
                    readonly property string from: root.next?.time || ""
                    readonly property string to: root.next?.endTime || ""

                    width: parent.width
                    //: From one time to another, e.g. 14:00 to 14:30
                    text: from === "" ? "" : to === "" ? root.clockTime(from) : qsTr("%1 to %2").arg(root.clockTime(from)).arg(root.clockTime(to))
                    color: SableLook.muted
                    font.pixelSize: SableLook.dp(14)
                }
            }
        }
    }

    Row {
        id: counts

        objectName: "sableLockCounts"
        anchors.bottom: foot.top
        anchors.bottomMargin: SableLook.dp(root.square ? 4 : 28)
        x: root.square ? root.margin : (parent.width - width) / 2
        height: SableLook.dp(44)
        spacing: SableLook.dp(26)
        visible: !root.peeking

        // Everything without an icon of its own is one bell.
        property int changes: 0
        readonly property var plain: {
            const all = {
                "first": null,
                "size": 0
            };
            for (let i = 0; changes >= 0 && i < stacks.count; ++i) {
                const count = stacks.itemAt(i);
                if (count?.stackIndex !== 0 || !count.plain)
                    continue;
                all.first = all.first || count;
                all.size += count.stackSize;
            }
            return all;
        }

        Repeater {
            id: stacks

            model: root.showsNew ? NotificationStacks : null
            onItemAdded: counts.changes += 1
            onItemRemoved: counts.changes += 1

            Count {
                id: rowCount

                width: countGlyph.width + SableLook.dp(8) + countText.width
                height: counts.height
                visible: stackIndex === 0 && (!plain || counts.plain.first === this) && x + width <= root.width - 2 * root.margin

                CountIcon {
                    id: countGlyph

                    anchors.verticalCenter: parent.verticalCenter
                    count: rowCount
                    width: SableLook.dp(26)
                    color: rowCount.pressed ? SableLook.accent : SableLook.ink
                }
                Label {
                    id: countText

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: rowCount.plain ? counts.plain.size : rowCount.stackSize
                    font.pixelSize: SableLook.dp(18)
                }
            }
        }
    }

    // A count opened: the apps on the left, the app's messages beside them.
    Item {
        id: peek

        objectName: "sableLockPeek"
        anchors.top: clockBlock.bottom
        anchors.topMargin: SableLook.dp(8)
        anchors.bottom: foot.top
        width: parent.width
        visible: root.peeking

        Flickable {
            id: rail

            x: SableLook.dp(12)
            width: SableLook.dp(84)
            height: parent.height
            contentHeight: railColumn.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: railColumn

                width: parent.width
                spacing: SableLook.dp(6)

                Repeater {
                    model: root.showsNew && root.peeking ? NotificationStacks : null

                    Count {
                        id: railCount

                        readonly property bool chosen: root.lock.expandedApp === appId

                        width: rail.width
                        height: SableLook.dp(68)
                        visible: stackIndex === 0

                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.width: SableLook.dp(2)
                            border.color: SableLook.accent
                            visible: railCount.chosen
                        }
                        Column {
                            anchors.centerIn: parent
                            spacing: SableLook.dp(1)

                            CountIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                count: railCount
                                width: SableLook.dp(24)
                                color: railCount.chosen ? SableLook.ink : SableLook.muted
                            }
                            Label {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(implicitWidth, rail.width - SableLook.dp(8))
                                text: root.nameOf(railCount.appId)
                                color: railCount.chosen ? SableLook.ink : SableLook.muted
                                font.pixelSize: SableLook.dp(12)
                            }
                            Label {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: railCount.stackSize
                                font.pixelSize: SableLook.dp(15)
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: railLine

            anchors.left: rail.right
            anchors.leftMargin: SableLook.dp(12)
            width: SableLook.dp(2)
            height: Math.min(parent.height, Math.max(railColumn.height, messages.contentHeight))
            color: SableLook.accent
        }

        ListView {
            id: messages

            objectName: "sableLockMessages"
            anchors.left: railLine.right
            anchors.leftMargin: SableLook.dp(16)
            anchors.right: parent.right
            anchors.rightMargin: SableLook.dp(16)
            height: parent.height
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.showsNew && root.peeking ? NotificationStacks : null
            onMovementStarted: root.lock.engaged()

            header: Label {
                width: messages.width
                height: implicitHeight + SableLook.dp(4)
                text: root.nameOf(root.lock.expandedApp)
                color: SableLook.muted
                font.pixelSize: SableLook.dp(13)
                font.weight: Font.DemiBold
            }

            delegate: MouseArea {
                id: message

                required property int notifId
                required property string appId
                required property string title
                required property string body
                required property var timestamp
                readonly property bool shown: appId === root.lock.expandedApp

                width: messages.width
                height: shown ? texts.height + SableLook.dp(16) : 0
                visible: shown
                Accessible.role: Accessible.Button
                Accessible.name: title + ", " + body
                Accessible.onPressAction: message.clicked(null)
                onClicked: {
                    HapticManager.light();
                    root.lock.engaged();
                    root.lock.notificationTapped(notifId, appId, title);
                }

                Rectangle {
                    anchors.fill: parent
                    color: SableLook.raised
                    visible: message.pressed
                }
                Column {
                    id: texts

                    y: SableLook.dp(8)
                    width: parent.width

                    Item {
                        width: parent.width
                        height: sender.height

                        Label {
                            id: sender

                            anchors.left: parent.left
                            anchors.right: when.left
                            anchors.rightMargin: SableLook.dp(8)
                            text: message.title
                            font.pixelSize: SableLook.dp(17)
                            font.weight: Font.DemiBold
                        }
                        Label {
                            id: when

                            anchors.right: parent.right
                            anchors.baseline: sender.baseline
                            text: Clock.format(new Date(message.timestamp), SettingsManagerCpp.timeFormat)
                            color: SableLook.muted
                            font.pixelSize: SableLook.dp(13)
                        }
                    }
                    Label {
                        width: parent.width
                        text: message.body.replace(/\s+/g, " ")
                        color: SableLook.muted
                        font.pixelSize: SableLook.dp(15)
                        visible: text !== ""
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: SableLook.hairline
                    color: SableLook.line
                }
            }
        }
    }

    Item {
        id: foot

        anchors.bottom: parent.bottom
        anchors.bottomMargin: SableLook.dp(8)
        x: SableLook.dp(12)
        width: parent.width - 2 * x
        height: SableLook.dp(root.square ? 50 : 72)
        // Quick settings open over the lock screen: its controls wait.
        visible: UIStore.quickSettingsHeight === 0

        FootButton {
            objectName: "sableLockTorch"
            iconName: "flashlight"
            name: qsTr("Torch")
            lit: SystemControlStore.isFlashlightOn
            visible: FlashlightManagerCpp.available && !root.peeking
            onClicked: {
                root.lock.engaged();
                SystemControlStore.toggleFlashlight();
            }
        }
        FootButton {
            objectName: "sableLockCollapse"
            iconName: "caret-down"
            name: qsTr("Collapse")
            labelled: true
            visible: root.peeking
            onClicked: {
                root.lock.engaged();
                root.lock.openStack("");
            }
        }
        Label {
            objectName: "sableLockHint"
            anchors.centerIn: parent
            // The fingerprint has its own mark there.
            visible: root.lock.comboLength === 0 && !root.lock.fingerprintReady && !root.peeking
            text: root.lock.fingerprintNote || (Security.faceLooking ? qsTr("Look at the phone to unlock") : root.square ? qsTr("Type your PIN to unlock") : qsTr("Swipe up to unlock"))
            color: SableLook.muted
            font.pixelSize: SableLook.dp(14)
        }
        FootButton {
            objectName: "sableLockCamera"
            anchors.right: parent.right
            iconName: "camera"
            name: qsTr("Camera")
            visible: !root.peeking
            onClicked: root.lock.cameraLaunched()
        }
        FootButton {
            objectName: "sableLockUnlock"
            anchors.right: parent.right
            iconName: "lock-simple"
            name: qsTr("Unlock")
            labelled: true
            visible: root.peeking
            onClicked: root.lock.unlockRequested()
        }
    }
}
