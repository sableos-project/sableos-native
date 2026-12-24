pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick

// The sound profiles over the home screen, from the speaker over Frames or Q held.
// The trackpad moves, Enter uses one, its first letter does too, Back closes.
FocusScope {
    id: picker

    property bool atHome: true
    property bool open: false

    signal closed

    function show() {
        open = true;
        list.currentIndex = SableLook.soundProfiles.indexOf(SableLook.soundProfile);
        list.forceActiveFocus();
    }

    function close() {
        if (!open)
            return;
        open = false;
        closed();
    }

    function use(profile) {
        SettingsManagerCpp.audioProfile = profile.id;
        close();
        // What it is like, where it makes a sound or a buzz at all.
        AudioManagerCpp.playNotificationSound();
        if (AudioManagerCpp.buzzes(true))
            HapticManager.medium();
    }

    onAtHomeChanged: if (!atHome)
        open = false
    visible: open

    Connections {
        target: SableLook

        function onProfilesAskedChanged() {
            picker.show();
        }
    }

    // Bedside dims the screen; the brightness from before comes back with any
    // other profile, also after a restart in between.
    readonly property string profile: SettingsManagerCpp.audioProfile
    onProfileChanged: _bedside()
    Component.onCompleted: _bedside()
    function _bedside() {
        const kept = String(SettingsManagerCpp.get("sable/beforeBedside", "") || "");
        if (profile === "bedside") {
            if (kept === "")
                SettingsManagerCpp.set("sable/beforeBedside", JSON.stringify({
                    auto: Display.autoBrightness,
                    level: Display.brightness
                }));
            Display.autoBrightness = false;
            Display.setBrightness(0.02);
        } else if (kept !== "") {
            SettingsManagerCpp.set("sable/beforeBedside", "");
            try {
                const before = JSON.parse(kept);
                Display.setBrightness(before.level);
                Display.autoBrightness = before.auto === true;
            } catch (e) {}
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: picker.close()

        Rectangle {
            anchors.fill: parent
            color: SableLook.black
            opacity: 0.7
        }
    }

    Rectangle {
        id: panel

        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.min(parent.height, title.height + list.contentHeight)
        color: SableLook.raised

        MouseArea {
            anchors.fill: parent
        }
        Rectangle {
            width: parent.width
            height: SableLook.dp(2)
            color: SableLook.accent
        }
        Text {
            id: title

            x: SableLook.dp(16)
            height: SableLook.dp(36)
            verticalAlignment: Text.AlignVCenter
            text: qsTr("Sound profile")
            color: SableLook.muted
            font.family: MTypography.fontFamily
            font.pixelSize: SableLook.dp(15)
            Accessible.role: Accessible.Heading
        }
        ListView {
            id: list

            objectName: "profileList"
            anchors {
                top: title.bottom
                bottom: parent.bottom
            }
            width: parent.width
            clip: true
            focus: true
            boundsBehavior: Flickable.StopAtBounds
            highlightMoveDuration: 0
            model: SableLook.soundProfiles
            Keys.onPressed: event => {
                switch (event.key) {
                case Qt.Key_Up:
                    decrementCurrentIndex();
                    break;
                case Qt.Key_Down:
                    incrementCurrentIndex();
                    break;
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Select:
                case Qt.Key_Space:
                    picker.use(SableLook.soundProfiles[currentIndex]);
                    break;
                case Qt.Key_Escape:
                case Qt.Key_Back:
                case Qt.Key_Backspace:
                    picker.close();
                    break;
                default:
                    // The held Q that opened this still repeats.
                    const typed = event.isAutoRepeat ? "" : event.text.toLowerCase();
                    const picked = typed === "" ? null : SableLook.soundProfiles.find(p => p.name.charAt(0).toLowerCase() === typed);
                    if (picked)
                        picker.use(picked);
                }
                event.accepted = true;
            }

            delegate: MouseArea {
                id: row

                required property var modelData
                required property int index
                readonly property bool lit: pressed || ListView.isCurrentItem
                readonly property bool used: modelData.id === SableLook.soundProfile.id

                objectName: "profile-" + modelData.id
                width: list.width
                height: SableLook.dp(46)
                onClicked: picker.use(modelData)
                Accessible.role: Accessible.RadioButton
                Accessible.name: modelData.name + ", " + modelData.detail
                Accessible.checked: used
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    color: SableLook.accent
                    visible: row.lit
                }
                GlyphIcon {
                    x: SableLook.dp(16)
                    anchors.verticalCenter: parent.verticalCenter
                    name: row.modelData.glyph
                    size: SableLook.dp(24)
                    color: row.lit ? SableLook.black : row.used ? SableLook.accent : SableLook.ink
                }
                Column {
                    anchors {
                        left: parent.left
                        leftMargin: SableLook.dp(54)
                        right: mark.left
                        rightMargin: SableLook.dp(8)
                        verticalCenter: parent.verticalCenter
                    }

                    Text {
                        width: parent.width
                        text: row.modelData.name
                        elide: Text.ElideRight
                        color: row.lit ? SableLook.black : SableLook.ink
                        font.family: MTypography.fontFamily
                        font.pixelSize: SableLook.dp(17)
                    }
                    Text {
                        width: parent.width
                        text: row.modelData.detail
                        elide: Text.ElideRight
                        color: row.lit ? SableLook.black : SableLook.muted
                        font.family: MTypography.fontFamily
                        font.pixelSize: SableLook.dp(13)
                    }
                }
                GlyphIcon {
                    id: mark

                    anchors.right: parent.right
                    anchors.rightMargin: SableLook.dp(16)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: row.used
                    name: "check"
                    size: SableLook.dp(22)
                    color: row.lit ? SableLook.black : SableLook.accent
                }
            }
        }
    }
}
