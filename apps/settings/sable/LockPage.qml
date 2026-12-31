import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

// How the phone locks and what opens it.
RowsPage {
    id: page

    // "set", "remove" or "combo" while the security service checks the secret.
    property string pending: ""
    property string pendingPin: ""
    property bool powerTwice: String(Settings.get("keys/powerTwice", "true")) === "true"

    function setPin(pin, password) {
        pending = "set";
        pendingPin = pin;
        Security.setQuickPIN(pin, password);
    }

    // After a wrong password the dialog comes back with the new PIN in it.
    function openPin(pin, error) {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/QuickPinDialog.qml"), {
            changing: Security.hasQuickPIN,
            startupPin: Security.dataEncryption === "open" || Security.dataEncryption === "pin",
            pin: pin,
            confirmation: pin,
            error: error
        });
        dialog.accepted.connect(() => page.setPin(dialog.pin, dialog.password));
    }

    function removePin() {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/RemovePinDialog.qml"), {
            dataLocked: Security.dataEncryption === "pin"
        });
        dialog.accepted.connect(() => {
            page.pending = "remove";
            Security.removeQuickPIN(dialog.password);
        });
    }

    function openCombo() {
        const dialog = pageStack.push(Qt.resolvedUrl("../pages/TrackpadComboDialog.qml"));
        dialog.accepted.connect(() => {
            page.pending = "combo";
            Security.setTrackpadCombo(dialog.first, dialog.pin);
        });
    }

    objectName: "lockPage"
    title: qsTr("Lock")
    note: pending !== "" ? qsTr("Checking…") : ""
    rows: [
        {
            id: "pin",
            icon: "password",
            title: qsTr("PIN"),
            detail: Security.hasQuickPIN ? qsTr("Opens the phone, as your password does") : qsTr("Quicker than your password"),
            value: Security.hasQuickPIN ? qsTr("Change") : qsTr("Add"),
            busy: page.pending !== "",
            act: () => page.openPin("", "")
        },
        {
            id: "delay",
            icon: "timer",
            title: qsTr("Lock after screen off"),
            detail: qsTr("Until then a swipe opens the phone"),
            value: (Logic.lockDelayOptions().find(o => o.seconds === Settings.autoLockTimeout) || {}).label || "",
            choices: Logic.lockDelayOptions().map(o => ({
                        name: o.label,
                        on: o.seconds === Settings.autoLockTimeout,
                        act: () => Settings.autoLockTimeout = o.seconds
                    }))
        },
        {
            id: "notifications",
            icon: "bell",
            title: qsTr("Notifications while locked"),
            detail: qsTr("Off: only after you open the phone"),
            on: Settings.showNotificationsOnLockScreen,
            act: on => Settings.showNotificationsOnLockScreen = on
        },
        {
            id: "camera",
            icon: "camera",
            title: qsTr("Camera with the power key"),
            detail: qsTr("Press it twice"),
            on: page.powerTwice,
            act: on => {
                page.powerTwice = on;
                Settings.set("keys/powerTwice", String(on));
            }
        },
        Security.hasFingerprintReader ? {
            id: "fingerprint",
            icon: "fingerprint",
            title: qsTr("Fingerprint"),
            detail: Logic.fingerprintSummary(Security.hasQuickPIN, Security.enrolledFingers),
            busy: !Security.hasQuickPIN,
            act: () => pageStack.push(Qt.resolvedUrl("../pages/FingerprintPage.qml"))
        } : null, Security.hasFaceCamera ? {
            id: "face",
            icon: "person",
            title: qsTr("Face unlock"),
            detail: !Security.hasQuickPIN ? qsTr("Add a PIN first") : Security.faceEnrolled ? qsTr("Look at the phone to open it") : qsTr("Not set up"),
            busy: !Security.hasQuickPIN,
            act: () => pageStack.push(Qt.resolvedUrl("FacePage.qml"))
        } : null, Power.hasTrackpad ? {
            id: "combo",
            icon: "gestures",
            title: qsTr("Trackpad pattern"),
            detail: Security.hasQuickPIN ? qsTr("Slides on the trackpad open the phone") : qsTr("Add a PIN first"),
            value: !Security.hasQuickPIN ? "" : Security.hasTrackpadCombo ? qsTr("Change") : qsTr("Add"),
            busy: !Security.hasQuickPIN || page.pending !== "",
            act: () => page.openCombo()
        } : null, Security.failedAttempts > 0 ? {
            id: "failed",
            icon: "alert",
            alert: true,
            note: true,
            title: qsTr("%n wrong attempts", "", Security.failedAttempts),
            detail: Security.isLockedOut ? SettingsController.lockoutStatusText(Security.isLockedOut, Security.lockoutSecondsRemaining) : qsTr("Since the phone was last opened")
        } : null,
        {
            id: "about",
            icon: "info",
            note: true,
            title: qsTr("Your password always works"),
            detail: qsTr("After 5 wrong attempts the phone makes you wait, longer each time.")
        }
    ].filter(r => r)
    more: [Security.hasQuickPIN && pending === "" ? {
            icon: "delete",
            name: qsTr("Remove PIN"),
            act: () => page.removePin()
        } : null, Security.hasTrackpadCombo && pending === "" ? {
            icon: "gestures",
            name: qsTr("Remove trackpad pattern"),
            act: () => page.removeCombo()
        } : null]

    function removeCombo() {
        const dialog = pageStack.push(Qt.resolvedUrl("RemoveComboDialog.qml"));
        dialog.accepted.connect(() => {
            page.pending = "combo";
            Security.setTrackpadCombo("", dialog.pin);
        });
    }

    Connections {
        target: Security

        function onTrackpadComboSaved() {
            page.pending = "";
            Notices.show(Security.hasTrackpadCombo ? qsTr("Trackpad pattern saved") : qsTr("Trackpad pattern removed"));
        }
        function onQuickPINChanged() {
            if (page.pending === "set" || page.pending === "remove")
                Notices.show(page.pending === "set" ? qsTr("PIN saved") : qsTr("PIN removed"));
            page.pending = "";
        }
        function onAuthenticationFailed(reason) {
            const was = page.pending;
            page.pending = "";
            if (was === "set")
                page.openPin(page.pendingPin, reason);
            else if (was !== "")
                Notices.show(reason);
        }
    }
}
