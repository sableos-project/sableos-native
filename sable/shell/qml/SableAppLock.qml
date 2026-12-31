pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import Sailfish.Silica 1.0 as Silica
import "../core/PinKeys.js" as PinKeys

// Over an app that asks for the phone's PIN (Vault's "Ask for the PIN"), until
// the PIN or the owner's finger opens it. It then stays open until the phone
// locks. While this is up the app gets no key and no touch.
FocusScope {
    id: lock

    // The app in front, "" while there is none or the phone is locked.
    property string appId: ""
    readonly property bool shut: appId !== "" && Tasks.shutApps.indexOf(appId) >= 0
    // The screen is on, so the reader may listen.
    property bool awake: true
    // A moment after it shut: the finger that unlocked the phone is not this
    // app's, and the lock screen lets go of the reader first.
    property bool settled: false
    readonly property bool digits: Security.hasQuickPIN
    readonly property bool finger: shut && settled && awake && Security.fingerprintAvailable && Security.fingerprintBlocked === "" && !Security.isLockedOut
    property string typed: ""
    property string refusal: ""
    // A PIN or password is with Security.
    property bool checking: false

    signal opened

    function press(key) {
        if (checking)
            return;
        refusal = "";
        if (key === "delete")
            typed = typed.slice(0, -1);
        else if (key === "enter")
            give(typed);
        else if (typed.length < 6) {
            typed += key;
            if (typed.length === 6)
                give(typed);
        }
    }

    function give(secret) {
        if (checking || secret.length < (digits ? 4 : 1))
            return;
        if (Security.isLockedOut) {
            refusal = qsTr("Locked for %1s").arg(Security.lockoutSecondsRemaining);
            return;
        }
        checking = true;
        if (digits)
            Security.authenticateQuickPIN(secret);
        else
            Security.authenticatePassword(secret);
    }

    function clear() {
        typed = "";
        line.text = "";
        checking = false;
    }

    function take() {
        if (digits)
            forceActiveFocus();
        else
            line.forceActiveFocus();
    }

    visible: shut
    onAppIdChanged: {
        clear();
        refusal = "";
    }
    onShutChanged: {
        clear();
        refusal = "";
        settled = false;
        if (shut)
            take();
        else if (appId !== "")
            opened();
        Qt.callLater(() => lock.settled = lock.shut);
    }
    onFingerChanged: {
        if (finger)
            Security.authenticateBiometric(0);
        else if (!SessionStore.isLocked)
            // The lock screen's own guard has the reader once locked.
            Security.cancelAuthentication();
    }

    Keys.onPressed: event => {
        const digit = PinKeys.digit(event.key);
        if (digits && digit !== "")
            press(digit);
        else if (digits && event.key === Qt.Key_Backspace)
            press("delete");
        else if (digits && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Select))
            press("enter");
        else if (event.key === Qt.Key_Escape || event.key === Qt.Key_Back)
            return;
        // No letter reaches the search or the app.
        event.accepted = true;
    }

    Connections {
        target: Security
        enabled: lock.shut && lock.settled

        function onAuthenticationSuccess() {
            const app = lock.appId;
            HapticManager.medium();
            lock.clear();
            Tasks.showApp(app);
        }
        function onAuthenticationFailed(reason) {
            HapticManager.heavy();
            lock.clear();
            lock.refusal = reason;
        }
        function onFingerprintMismatch(message) {
            HapticManager.heavy();
            lock.refusal = message;
        }
    }

    Rectangle {
        anchors.fill: parent
        color: SableLook.black

        MouseArea {
            anchors.fill: parent
            onClicked: lock.take()
        }
    }
    Column {
        id: words

        readonly property bool beside: lock.width > lock.height * 0.8

        x: SableLook.dp(20)
        y: beside ? (parent.height - height) / 2 : (parent.height - pad.height - height) / 2
        width: (beside ? pad.x : parent.width) - 2 * x
        spacing: SableLook.dp(9)

        GlyphIcon {
            name: "lock"
            size: SableLook.dp(34)
            color: SableLook.accent
        }
        Text {
            objectName: "appLockTitle"
            width: parent.width
            wrapMode: Text.Wrap
            text: AppModel.findById(lock.appId)?.name || lock.appId
            textFormat: Text.PlainText
            color: SableLook.ink
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(20)
        }
        Text {
            objectName: "appLockText"
            width: parent.width
            wrapMode: Text.Wrap
            text: lock.checking ? qsTr("Checking") : lock.refusal || (lock.finger ? qsTr("Your PIN, or touch the fingerprint sensor") : lock.digits ? qsTr("Your phone's PIN") : qsTr("Your phone's password"))
            color: lock.refusal && !lock.checking ? SableLook.alert : SableLook.muted
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(15)
        }
        Row {
            visible: lock.digits
            spacing: SableLook.dp(9)

            Repeater {
                model: Math.max(4, lock.typed.length)

                Rectangle {
                    required property int index

                    width: SableLook.dp(12)
                    height: width
                    radius: width / 2
                    color: index < lock.typed.length ? SableLook.ink : "transparent"
                    border.width: SableLook.hairline
                    border.color: index < lock.typed.length ? SableLook.ink : SableLook.muted
                }
            }
        }
        Rectangle {
            visible: !lock.digits
            width: parent.width
            height: SableLook.dp(44)
            color: SableLook.raised

            TextInput {
                id: line

                objectName: "appLockLine"
                anchors.fill: parent
                anchors.margins: SableLook.dp(10)
                verticalAlignment: TextInput.AlignVCenter
                clip: true
                echoMode: TextInput.Password
                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                color: SableLook.ink
                font.family: Silica.Theme.fontFamily
                font.pixelSize: SableLook.dp(17)
                onTextEdited: lock.refusal = ""
                onAccepted: lock.give(text)
            }
        }
    }
    Grid {
        id: pad

        visible: lock.digits
        x: parent.width - width
        y: parent.height - height
        width: words.beside ? SableLook.dp(180) : parent.width
        height: words.beside ? parent.height : parent.height * 0.55
        columns: 3

        Repeater {
            model: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "delete", "0", "enter"]

            MouseArea {
                id: key

                required property string modelData

                objectName: "appLock" + modelData
                width: pad.width / 3
                height: pad.height / 4
                onClicked: {
                    lock.take();
                    lock.press(modelData);
                }
                Accessible.role: Accessible.Button
                Accessible.name: modelData
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    color: key.pressed ? SableLook.raised : SableLook.black
                    border.width: SableLook.hairline
                    border.color: SableLook.line
                }
                Text {
                    visible: key.modelData.length === 1
                    anchors.centerIn: parent
                    text: key.modelData
                    color: SableLook.ink
                    font.family: Silica.Theme.fontFamily
                    font.pixelSize: SableLook.dp(25)
                    font.weight: Font.Light
                }
                GlyphIcon {
                    visible: key.modelData.length > 1
                    anchors.centerIn: parent
                    name: key.modelData === "enter" ? "check" : "backspace"
                    size: SableLook.dp(23)
                    color: key.modelData === "enter" && lock.typed.length >= 4 ? SableLook.accent : SableLook.muted
                }
            }
        }
    }
}
