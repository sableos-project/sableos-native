pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import QtQml.Models
import Sailfish.Silica 1.0 as Silica
import "../core/Clock.js" as Clock

// Quick settings: the date, the switches two across, the brightness and the
// notifications. Lies in Marathon's MarathonQuickSettings, which opens, shuts
// and scrolls it, knows the switches and does what they ask. The keyboard and
// the trackpad go through it too.
FocusScope {
    id: root

    objectName: "sableQuick"

    // The MarathonQuickSettings around this.
    required property var shade
    // A square screen has no room for every switch above the notifications.
    readonly property bool folds: Constants.isSquareScreen
    property bool unfolded: false
    // What the keyboard is on; "" until a key is used.
    property string at: ""

    signal reveal(Item item)

    readonly property var _order: ["refresh", "wifi", "cellular", "bluetooth", "sound", "torch", "airplane"]
    // Silent is one of the sound profiles.
    readonly property var switches: {
        const known = shade.tiles.filter(t => t.id !== "silent").map(t => _described(t));
        known.push({
            "id": "sound",
            "icon": SableLook.soundProfile.glyph,
            "name": qsTr("Sound"),
            "detail": SableLook.soundProfile.name,
            "on": SableLook.soundProfile.id !== "silent",
            "route": "sound",
            "opens": true
        });
        known.push({
            "id": "lowpower",
            "icon": "leaf",
            "name": qsTr("Battery saver"),
            "detail": shade.batteryText,
            "on": SystemControlStore.isLowPowerMode,
            "route": "battery"
        });
        known.push({
            "id": "screenshot",
            "icon": "camera-plus",
            "name": qsTr("Screenshot"),
            "detail": qsTr("Of what is under this"),
            "on": false
        });
        const place = t => {
            const i = root._order.indexOf(t.id);
            return i < 0 ? root._order.length : i;
        };
        return known.map((t, i) => ({
                    "t": t,
                    "i": i
                })).sort((a, b) => place(a.t) - place(b.t) || a.i - b.i).map(e => e.t);
    }
    readonly property bool more: folds && switches.length > 6
    // By id: what they say changes every few seconds, and the rows stay.
    readonly property var _wanted: (more && !unfolded ? switches.slice(0, 6) : switches).map(t => t.id)
    property var shownIds: []
    readonly property bool showsMessages: !SessionStore.isLocked
    readonly property bool showsVolume: !folds || unfolded

    function _described(t) {
        const names = {
            "wifi": qsTr("Wi-Fi"),
            "cellular": qsTr("Mobile data"),
            "bluetooth": qsTr("Bluetooth"),
            "airplane": qsTr("Flight mode"),
            "dnd": qsTr("Do not disturb"),
            "nightlight": qsTr("Night light"),
            "rotation": qsTr("Auto-rotate"),
            "vibration": qsTr("Vibration")
        };
        const name = names[t.id] || t.label;
        let detail = t.status || (t.on ? qsTr("On") : qsTr("Off"));
        // What it is joined to says more than how strong it is.
        if (t.id === "wifi" && t.on && SystemStatusStore.wifiConnected && SystemStatusStore.wifiNetwork !== "")
            detail = SystemStatusStore.wifiNetwork;
        else if (t.id === "cellular" && t.on)
            detail = [SystemStatusStore.carrier, SystemStatusStore.dataType].filter(Boolean).join(", ") || t.status;
        else if (t.id === "bluetooth" && t.on && t.label !== name)
            detail = t.label;
        return {
            "id": t.id,
            "icon": t.icon,
            "name": name,
            "detail": detail,
            "on": t.on,
            "available": t.available,
            "route": t.route || "",
            "opens": ["wifi", "cellular", "bluetooth"].indexOf(t.id) >= 0
        };
    }

    function byId(id) {
        return switches.find(t => t.id === id) || null;
    }

    function press(id) {
        HapticManager.light();
        if (id === "sound") {
            shade.closed();
            SableLook.profilesAsked++;
        } else if (id === "screenshot") {
            shade.doAction(id);
        } else {
            shade.toggle(id);
        }
    }

    function details(id) {
        const tile = byId(id);
        if (id === "hotspot")
            shade.hold(id);
        else if (tile && tile.route)
            shade.openSettings(tile.route);
    }

    function openMessage(id) {
        NotificationService.clickNotification(id);
        NotificationService.markAsRead(id);
        shade.closed();
    }

    // The keyboard's rows, top to bottom.
    function _rows() {
        const rows = [["edit", "power", "settings"].filter(id => id !== "power" || shade.powerShown)];
        for (let i = 0; i < shownIds.length; i += 2)
            rows.push(shownIds.slice(i, i + 2).map(id => "switch-" + id));
        if (more)
            rows.push(["more"]);
        rows.push(["brightness"]);
        if (warmth.visible)
            rows.push(["warmth"]);
        if (showsVolume)
            rows.push(["volume"]);
        if (shade.mediaShown)
            rows.push(["previous", "play", "next"]);
        if (messages.count > 0) {
            rows.push(["clear"]);
            for (let i = 0; i < messages.count; i++)
                rows.push(["message-" + (messages.itemAt(i) as MessageRow).notifId]);
        }
        return rows;
    }

    function _step(across, down) {
        const rows = _rows();
        const y = rows.findIndex(row => row.indexOf(at) >= 0);
        if (y < 0) {
            at = rows[1][0];
            return;
        }
        const x = rows[y].indexOf(at);
        if (across !== 0) {
            const slider = [brightness, warmth, volume].find(s => s.key === at);
            if (slider)
                slider.nudge(across * 5);
            else
                at = rows[y][Math.max(0, Math.min(rows[y].length - 1, x + across))];
            return;
        }
        const next = rows[Math.max(0, Math.min(rows.length - 1, y + down))];
        at = next[Math.min(x, next.length - 1)];
    }

    function _choose() {
        if (at.startsWith("switch-")) {
            press(at.slice(7));
            return;
        }
        if (at.startsWith("message-")) {
            openMessage(Number(at.slice(8)));
            return;
        }
        switch (at) {
        case "edit":
            shade.openSettings("quicksettings");
            break;
        case "power":
            shade.doAction("power");
            break;
        case "settings":
            shade.toggle("settings");
            break;
        case "more":
            unfolded = !unfolded;
            break;
        case "brightness":
            if (shade.autoBrightnessShown)
                shade.toggle("autobrightness");
            break;
        case "previous":
            shade.control(() => MPRIS2Controller.previous());
            break;
        case "play":
            shade.control(() => MPRIS2Controller.playPause());
            break;
        case "next":
            shade.control(() => MPRIS2Controller.next());
            break;
        case "clear":
            NotificationService.dismissAllNotifications();
            break;
        }
    }

    function _remove() {
        if (!at.startsWith("message-"))
            return;
        const id = at.slice(8);
        for (let i = 0; i < messages.count; i++) {
            const row = messages.itemAt(i) as MessageRow;
            if (String(row.notifId) !== id || row.ongoing)
                continue;
            const next = (messages.itemAt(i + 1) || messages.itemAt(i - 1)) as MessageRow;
            at = next ? "message-" + next.notifId : "brightness";
            NotificationService.dismissNotification(row.notifId);
            return;
        }
    }

    function reset() {
        at = "";
        unfolded = false;
    }

    on_WantedChanged: _sync()
    Component.onCompleted: _sync()
    function _sync() {
        if (JSON.stringify(_wanted) !== JSON.stringify(shownIds))
            shownIds = _wanted;
    }

    implicitHeight: page.height
    Keys.onPressed: event => {
        event.accepted = true;
        switch (event.key) {
        case Qt.Key_Up:
            return _step(0, -1);
        case Qt.Key_Down:
            return _step(0, 1);
        case Qt.Key_Left:
            return _step(-1, 0);
        case Qt.Key_Right:
            return _step(1, 0);
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
        case Qt.Key_Space:
            if (!event.isAutoRepeat)
                _choose();
            return;
        case Qt.Key_Menu:
            if (at.startsWith("switch-"))
                details(at.slice(7));
            return;
        case Qt.Key_Delete:
            return _remove();
        case Qt.Key_Backspace:
            if (at.startsWith("message-"))
                return _remove();
            return shade.closed();
        case Qt.Key_Escape:
        case Qt.Key_Back:
            return shade.closed();
        }
        event.accepted = false;
    }

    SortFilterProxyModel {
        id: newest

        model: NotificationService
        // Newest first; the same second, the later one first.
        sorters: [
            RoleSorter {
                roleName: "timestamp"
                sortOrder: Qt.DescendingOrder
            },
            RoleSorter {
                roleName: "id"
                sortOrder: Qt.DescendingOrder
            }
        ]
    }

    Column {
        id: page

        width: root.width

        Item {
            width: parent.width
            height: SableLook.dp(46)

            Label {
                objectName: "dateLabel"
                anchors {
                    left: parent.left
                    leftMargin: SableLook.dp(16)
                    right: buttons.left
                    verticalCenter: parent.verticalCenter
                }
                text: SystemStatusStore.dateString
                font.pixelSize: SableLook.dp(21)
            }
            Row {
                id: buttons

                anchors.right: parent.right
                anchors.rightMargin: SableLook.dp(16)
                height: parent.height

                PressIcon {
                    key: "edit"
                    name: "pencil-simple"
                    label: qsTr("Choose the switches")
                }
                PressIcon {
                    key: "power"
                    name: "power"
                    label: qsTr("Power")
                    visible: root.shade.powerShown
                }
                PressIcon {
                    key: "settings"
                    name: "gear-six"
                    label: qsTr("Settings")
                }
            }
        }
        Line {}
        Grid {
            width: parent.width
            columns: 2

            Repeater {
                model: root.shownIds
                delegate: SwitchCell {}
            }
        }
        Column {
            width: parent.width
            visible: root.shade.hotspotDetailsShown && !SessionStore.isLocked

            Label {
                x: SableLook.dp(16)
                width: parent.width - 2 * x
                height: SableLook.dp(30)
                verticalAlignment: Text.AlignVCenter
                font.pixelSize: SableLook.dp(14)
                text: qsTr("Hotspot %1, password %2").arg(SystemControlStore.hotspotSsid).arg(SystemControlStore.hotspotPassword)
            }
            Line {}
        }
        MouseArea {
            id: moreRow

            readonly property bool lit: root.at === "more"

            objectName: "quick-more"
            width: parent.width
            height: SableLook.dp(34)
            visible: root.more
            onClicked: root.unfolded = !root.unfolded
            onLitChanged: if (lit)
                root.reveal(moreRow)
            Accessible.role: Accessible.Button
            Accessible.name: moreLabel.text
            Accessible.onPressAction: clicked(null)

            Label {
                id: moreLabel

                x: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                text: root.unfolded ? qsTr("Fewer switches") : qsTr("%n more switch(es)", "", root.switches.length - 6)
                color: SableLook.muted
                font.pixelSize: SableLook.dp(14)
            }
            GlyphIcon {
                anchors.right: parent.right
                anchors.rightMargin: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                name: root.unfolded ? "caret-up" : "caret-down"
                size: SableLook.dp(16)
                color: SableLook.muted
            }
            Line {
                anchors.bottom: parent.bottom
            }
            Ring {
                visible: moreRow.lit
            }
        }
        SlideRow {
            id: brightness

            key: "brightness"
            // Tapped, the sun turns automatic brightness on and off.
            glyph: "sun"
            glyphLit: root.shade.autoBrightnessShown && SystemControlStore.isAutoBrightnessOn
            pressable: root.shade.autoBrightnessShown
            label: glyphLit ? qsTr("Auto") : qsTr("Brightness")
            value: SystemControlStore.brightness
            onMoved: v => SystemControlStore.setBrightnessFromUser(v)
            onPressed: root.shade.toggle("autobrightness")
        }
        SlideRow {
            id: warmth

            key: "warmth"
            visible: SystemControlStore.hasWarmLight && SystemControlStore.isNightLightOn
            glyph: "moon"
            label: qsTr("Warmth")
            value: SystemControlStore.nightLightWarmth
            onMoved: v => SystemControlStore.setNightLightWarmth(v)
        }
        SlideRow {
            id: volume

            key: "volume"
            visible: root.showsVolume
            glyph: "speaker-high"
            label: qsTr("Volume")
            value: SystemControlStore.volume
            onMoved: v => SystemControlStore.setVolume(v)
        }
        Line {}

        // What is playing.
        MouseArea {
            id: media

            objectName: "quick-media"
            width: parent.width
            height: SableLook.dp(56)
            visible: root.shade.mediaShown
            onClicked: {
                root.shade.closed();
                root.shade.launchApp({
                    "id": MPRIS2Controller.desktopEntry || "music"
                });
            }

            GlyphIcon {
                x: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                name: "music-notes"
                size: SableLook.dp(24)
                color: SableLook.accent
            }
            Column {
                anchors {
                    left: parent.left
                    leftMargin: SableLook.dp(56)
                    right: transport.left
                    rightMargin: SableLook.dp(8)
                    verticalCenter: parent.verticalCenter
                }

                Label {
                    objectName: "mediaTitle"
                    width: parent.width
                    text: MPRIS2Controller.trackTitle || MPRIS2Controller.trackArtist || MPRIS2Controller.playerName
                }
                Label {
                    width: parent.width
                    visible: text !== ""
                    text: MPRIS2Controller.trackTitle ? MPRIS2Controller.trackArtist : ""
                    color: SableLook.muted
                    font.pixelSize: SableLook.dp(14)
                }
            }
            Row {
                id: transport

                anchors.right: parent.right
                anchors.rightMargin: SableLook.dp(16)
                height: parent.height

                PressIcon {
                    key: "previous"
                    name: "skip-back"
                    label: qsTr("Previous")
                    enabled: MPRIS2Controller.canGoPrevious
                }
                PressIcon {
                    key: "play"
                    name: MPRIS2Controller.isPlaying ? "pause" : "play"
                    label: MPRIS2Controller.isPlaying ? qsTr("Pause") : qsTr("Play")
                }
                PressIcon {
                    key: "next"
                    name: "skip-forward"
                    label: qsTr("Next")
                    enabled: MPRIS2Controller.canGoNext
                }
            }
            Line {
                anchors.bottom: parent.bottom
            }
        }

        Rectangle {
            width: parent.width
            height: SableLook.dp(29)
            color: SableLook.heading
            visible: root.showsMessages

            Label {
                x: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                text: messages.count > 0 ? qsTr("Notifications") : qsTr("No notifications")
                color: SableLook.muted
                font.pixelSize: SableLook.dp(13)
                font.weight: Font.DemiBold
            }
            MouseArea {
                id: clear

                readonly property bool lit: root.at === "clear"

                objectName: "quick-clear"
                anchors.right: parent.right
                width: clearLabel.width + SableLook.dp(32)
                height: parent.height
                visible: messages.count > 0
                onClicked: NotificationService.dismissAllNotifications()
                onLitChanged: if (lit)
                    root.reveal(clear)
                Accessible.role: Accessible.Button
                Accessible.name: clearLabel.text
                Accessible.onPressAction: clicked(null)

                Label {
                    id: clearLabel

                    anchors.centerIn: parent
                    text: qsTr("Clear all")
                    color: clear.pressed || clear.lit ? SableLook.accent : SableLook.muted
                    font.pixelSize: SableLook.dp(13)
                }
                Ring {
                    visible: clear.lit
                }
            }
            Line {
                anchors.bottom: parent.bottom
            }
        }
        Repeater {
            id: messages

            model: root.showsMessages ? newest : null
            delegate: MessageRow {}
        }
    }

    component Label: Text {
        color: SableLook.ink
        font.family: Silica.Theme.fontFamily
        font.pixelSize: SableLook.dp(17)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        maximumLineCount: 1
    }

    component Line: Rectangle {
        width: parent.width
        height: SableLook.hairline
        color: SableLook.line
    }

    // Where the keyboard is.
    component Ring: Rectangle {
        anchors.fill: parent
        color: "transparent"
        border.width: SableLook.dp(2)
        border.color: SableLook.accent
    }

    component PressIcon: MouseArea {
        id: icon

        property string key
        property string label
        property alias name: glyph.name
        readonly property bool lit: root.at === key

        objectName: "quick-" + key
        width: SableLook.dp(44)
        height: parent.height
        opacity: enabled ? 1 : 0.4
        onClicked: {
            root.at = key;
            root._choose();
            root.at = "";
        }
        onLitChanged: if (lit)
            root.reveal(icon)
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: clicked(null)

        GlyphIcon {
            id: glyph

            anchors.centerIn: parent
            size: SableLook.dp(23)
            color: icon.pressed ? SableLook.accent : SableLook.ink
        }
        Ring {
            visible: icon.lit
        }
    }

    // One switch: its disc is lit while it is on.
    component SwitchCell: MouseArea {
        id: cell

        required property string modelData
        required property int index
        readonly property var tile: root.byId(modelData)
        readonly property bool on: tile?.on ?? false
        readonly property bool opens: tile?.opens ?? false
        readonly property bool lit: root.at === "switch-" + modelData

        objectName: "quick-switch-" + modelData
        width: root.width / 2
        height: SableLook.dp(53)
        enabled: tile?.available !== false
        opacity: enabled ? 1 : 0.4
        // The end of one with an arrow opens its page.
        onClicked: mouse => {
            if (opens && mouse && mouse.x > width - SableLook.dp(40))
                root.details(modelData);
            else
                root.press(modelData);
        }
        onPressAndHold: root.details(modelData)
        onLitChanged: if (lit)
            root.reveal(cell)
        Accessible.role: Accessible.CheckBox
        Accessible.checkable: true
        Accessible.checked: on
        Accessible.name: (tile?.name ?? "") + ", " + (tile?.detail ?? "")
        Accessible.onPressAction: root.press(modelData)

        Rectangle {
            anchors.fill: parent
            color: SableLook.raised
            visible: cell.pressed
        }
        Rectangle {
            id: disc

            x: SableLook.dp(14)
            anchors.verticalCenter: parent.verticalCenter
            width: SableLook.dp(34)
            height: width
            radius: width / 2
            color: cell.on ? SableLook.accent : "transparent"
            border.width: cell.on ? 0 : SableLook.dp(1.5)
            border.color: SableLook.muted

            GlyphIcon {
                anchors.centerIn: parent
                name: cell.tile?.icon ?? ""
                size: SableLook.dp(20)
                color: cell.on ? SableLook.black : SableLook.ink
            }
        }
        Column {
            anchors {
                left: disc.right
                leftMargin: SableLook.dp(12)
                right: parent.right
                rightMargin: SableLook.dp(cell.opens ? 34 : 8)
                verticalCenter: parent.verticalCenter
            }

            Label {
                width: parent.width
                text: cell.tile?.name ?? ""
                font.pixelSize: SableLook.dp(16)
            }
            Label {
                objectName: "detail"
                width: parent.width
                text: cell.tile?.detail ?? ""
                color: SableLook.muted
                font.pixelSize: SableLook.dp(13)
            }
        }
        GlyphIcon {
            anchors.right: parent.right
            anchors.rightMargin: SableLook.dp(14)
            anchors.verticalCenter: parent.verticalCenter
            visible: cell.opens
            name: "caret-right"
            size: SableLook.dp(15)
            color: SableLook.muted
        }
        Line {
            anchors.bottom: parent.bottom
        }
        Rectangle {
            anchors.right: parent.right
            width: SableLook.hairline
            height: parent.height
            color: SableLook.line
            visible: cell.index % 2 === 0
        }
        Ring {
            visible: cell.lit
        }
    }

    component SlideRow: Item {
        id: slide

        property string key
        property string glyph
        property bool glyphLit: false
        property bool pressable: false
        property string label
        property real value: 0
        readonly property bool lit: root.at === key
        // The finger's place counts until what it set comes back.
        readonly property real shown: track.pressed ? track.dragged : value

        signal moved(real v)
        signal pressed

        function nudge(by) {
            moved(Math.max(0, Math.min(100, value + by)));
        }

        objectName: "quick-" + key
        width: parent.width
        height: SableLook.dp(43)
        onLitChanged: if (lit)
            root.reveal(slide)
        Accessible.role: Accessible.Slider
        Accessible.name: label
        Accessible.onIncreaseAction: nudge(5)
        Accessible.onDecreaseAction: nudge(-5)

        MouseArea {
            width: name.x
            height: parent.height
            enabled: slide.pressable
            onClicked: slide.pressed()
            Accessible.role: Accessible.CheckBox
            Accessible.name: qsTr("Automatic brightness")
            Accessible.checked: slide.glyphLit
            Accessible.ignored: !slide.pressable
            Accessible.onPressAction: clicked(null)

            GlyphIcon {
                x: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                name: slide.glyph
                size: SableLook.dp(23)
                color: slide.glyphLit ? SableLook.accent : SableLook.ink
            }
        }
        Label {
            id: name

            x: SableLook.dp(52)
            width: SableLook.dp(78)
            anchors.verticalCenter: parent.verticalCenter
            text: slide.label
            font.pixelSize: SableLook.dp(15)
        }
        MouseArea {
            id: track

            readonly property real from: SableLook.dp(8)
            readonly property real span: width - 2 * from
            property real dragged: 0

            function follow(x) {
                dragged = Math.max(0, Math.min(100, (x - from) / span * 100));
                slide.moved(dragged);
            }

            objectName: "track"
            x: SableLook.dp(130)
            width: parent.width - x - SableLook.dp(8)
            height: parent.height
            // A slide sideways is the slider's, not the page's.
            preventStealing: true
            onPressed: mouse => follow(mouse.x)
            onPositionChanged: mouse => follow(mouse.x)

            Rectangle {
                x: track.from
                anchors.verticalCenter: parent.verticalCenter
                width: track.span
                height: SableLook.dp(4)
                color: SableLook.outline

                Rectangle {
                    width: parent.width * slide.shown / 100
                    height: parent.height
                    color: SableLook.accent
                }
            }
            Rectangle {
                x: track.from + track.span * slide.shown / 100 - width / 2
                anchors.verticalCenter: parent.verticalCenter
                width: SableLook.dp(19)
                height: width
                radius: width / 2
                color: SableLook.ink
            }
        }
        Ring {
            visible: slide.lit
        }
    }

    // One notification: a tap opens it, a swipe to a side deletes it.
    component MessageRow: MouseArea {
        id: row

        required property var model
        required property int index
        required property string appId
        required property string title
        required property string body
        required property string icon
        required property var timestamp
        required property bool isRead
        readonly property int notifId: model.id
        readonly property bool ongoing: !!model.ongoing
        readonly property bool missedCall: icon === "phone-x"
        readonly property string glyph: missedCall ? "phone-x" : SableLook.glyph(appId)
        readonly property string time: Clock.format(new Date(timestamp), SettingsManagerCpp.timeFormat)
        readonly property bool lit: root.at === "message-" + notifId

        objectName: "quick-message-" + notifId
        width: root.width
        height: SableLook.dp(48)
        drag.target: ongoing ? null : face
        drag.axis: Drag.XAxis
        onClicked: root.openMessage(notifId)
        onReleased: {
            if (Math.abs(face.x) > width * 0.35)
                NotificationService.dismissNotification(notifId);
            face.x = 0;
        }
        onCanceled: face.x = 0
        onLitChanged: if (lit)
            root.reveal(row)
        Accessible.role: Accessible.ListItem
        Accessible.name: [isRead ? "" : qsTr("New"), title, body, time].filter(t => t !== "").join(", ")
        Accessible.onPressAction: root.openMessage(notifId)

        Rectangle {
            id: face

            width: row.width
            height: row.height
            color: row.pressed ? SableLook.raised : SableLook.black

            Rectangle {
                width: SableLook.dp(3)
                height: parent.height
                color: SableLook.accent
                visible: !row.isRead
            }
            GlyphIcon {
                x: SableLook.dp(18)
                anchors.verticalCenter: parent.verticalCenter
                visible: row.glyph !== ""
                name: row.glyph
                size: SableLook.dp(23)
                color: row.missedCall ? SableLook.alert : SableLook.accent
            }
            // Another app's own icon, or a bell.
            NotificationIcon {
                x: SableLook.dp(18)
                anchors.verticalCenter: parent.verticalCenter
                visible: row.glyph === ""
                source: AppModel.count === 0 ? "" : AppModel.findById(row.appId).icon || ""
                size: SableLook.dp(23)
                color: SableLook.ink
            }
            Column {
                anchors {
                    left: parent.left
                    leftMargin: SableLook.dp(56)
                    right: when.left
                    rightMargin: SableLook.dp(12)
                    verticalCenter: parent.verticalCenter
                }

                Label {
                    width: parent.width
                    text: row.title || row.body
                    font.weight: row.isRead ? Font.Normal : Font.DemiBold
                    font.pixelSize: SableLook.dp(16)
                }
                Label {
                    width: parent.width
                    visible: row.title !== "" && row.body !== ""
                    text: row.body.replace(/\s+/g, " ")
                    color: SableLook.muted
                    font.pixelSize: SableLook.dp(13)
                }
            }
            Label {
                id: when

                anchors.right: parent.right
                anchors.rightMargin: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                text: row.time
                color: SableLook.muted
                font.pixelSize: SableLook.dp(13)
            }
            Line {
                anchors.bottom: parent.bottom
            }
        }
        Ring {
            visible: row.lit
        }
    }
}
