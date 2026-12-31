import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

// Security and privacy, all in one place: the lock, what apps may use, the
// Vault and Spaces, and what protects the phone or does not.
RowsPage {
    id: page

    function push(name) {
        pageStack.push(Qt.resolvedUrl(name));
    }

    function lockSummary() {
        if (!Security.hasQuickPIN)
            return qsTr("Your password. No PIN");
        const delay = Logic.lockDelayOptions().find(o => o.seconds === Settings.autoLockTimeout);
        const how = Security.fingerprintAvailable && Security.faceEnrolled ? qsTr("PIN, fingerprint and face") : Security.fingerprintAvailable ? qsTr("PIN and fingerprint") : Security.faceEnrolled ? qsTr("PIN and face") : qsTr("PIN");
        return !delay ? how : delay.seconds === 0 ? qsTr("%1, at once").arg(how) : qsTr("%1, after %2").arg(how).arg(delay.label);
    }

    function has(app) {
        return !!(Apps.getApp(app) || {}).id;
    }

    objectName: "sableSecurityPage"
    title: qsTr("Security and privacy")
    rows: [
        {
            id: "lock",
            icon: "lock",
            title: qsTr("Lock"),
            detail: page.lockSummary(),
            act: () => page.push("LockPage.qml")
        },
        {
            id: "access",
            icon: "access",
            title: qsTr("App access"),
            detail: qsTr("Camera, microphone, location and more"),
            act: () => page.push("AccessPage.qml")
        },
        page.has("vault") ? {
            id: "vault",
            icon: "vault",
            title: qsTr("Vault"),
            detail: qsTr("Private, offline and paused apps"),
            act: () => Navigation.launchApp("vault")
        } : null, page.has("spaces") ? {
            id: "spaces",
            icon: "briefcase",
            title: qsTr("Spaces"),
            detail: qsTr("Work apart, with its own files"),
            act: () => Navigation.launchApp("spaces")
        } : null, Power.hasPrivacySwitch ? {
            id: "privacyswitch",
            icon: "private",
            title: qsTr("Privacy switch"),
            detail: Logic.privacySwitchSummary(Settings.privacySwitch),
            act: () => page.push("../pages/PrivacySwitchPage.qml")
        } : null,
        {
            id: "storage",
            section: qsTr("Phone"),
            icon: "storage",
            title: qsTr("Storage"),
            detail: Security.dataEncryption === "pin" ? qsTr("Encrypted, opens with your PIN") : Logic.dataEncryptionValue(Security.dataEncryption),
            alert: Security.dataEncryption !== "pin",
            act: () => page.push("LimitsPage.qml")
        },
        AdBlocking.available ? {
            id: "adblock",
            section: qsTr("Phone"),
            icon: "block",
            title: qsTr("Ads and trackers"),
            detail: Logic.adBlockSummary(AdBlocking.mode, AdBlocking.domains, AdBlocking.updating),
            act: () => page.push("../pages/AdBlockPage.qml")
        } : null, Security.remoteConnection !== "unavailable" ? {
            id: "remote",
            section: qsTr("Phone"),
            icon: "plugs",
            title: qsTr("Remote connection"),
            detail: Security.remoteConnection === "on" ? qsTr("On") : qsTr("Off"),
            act: () => page.push("../pages/DeveloperPage.qml")
        } : null,
        {
            id: "limits",
            section: qsTr("Phone"),
            icon: "alert",
            alert: true,
            title: qsTr("What is not protected"),
            detail: qsTr("What to know about this phone"),
            act: () => page.push("LimitsPage.qml")
        }
    ].filter(r => r)
}
