import QtQuick
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "SettingsLogic.js" as Logic

// What the main page lists on this phone, and the state it shows of each.
Item {
    id: overview

    // Only present once the app runner shares the shell's wallpaper list.
    readonly property var wallpapers: typeof Wallpapers !== "undefined" ? Wallpapers : null

    // No mobile network entry on devices without a modem, no erasing
    // where the image can't erase itself, no online updates on SableOS, which
    // are not made yet, no Android apps without Android,
    // no developer tools without SSH, no back screen
    // without one and no assistant key without the key.
    function present(entries) {
        return entries.filter(e => (e.page !== "cellular" || Modem.available) && (e.page !== "backscreen" || String(Settings.get("backScreen/there", "false")) === "true") && (e.page !== "erase" || Security.canEraseAllContent) && (e.page !== "updates" || !SettingsController.osVersion.startsWith("SableOS")) && (e.page !== "android" || AndroidApps.available) && (e.page !== "developer" || Security.remoteConnection !== "unavailable") && (e.page !== "assistkey" || Power.hasAssistKey && !Power.hasFnKey) && (e.page !== "keys" || Power.hasFnKey || SettingsController.deviceImageId === "unihertz-titan2") && (e.page !== "privacyswitch" || Power.hasPrivacySwitch) && (e.page !== "nfc" || Power.hasNfc) && (e.page !== "trackpad" || Power.hasTrackpad || Power.hasTouchKeys || SettingsController.deviceImageId === "unihertz-titan2")).map(e => e.page === "trackpad" && (Power.hasTouchKeys || SettingsController.deviceImageId === "unihertz-titan2") ? Object.assign({}, e, {
                title: qsTr("Swipes on the keys")
            }) : e);
    }

    function summary(name) {
        switch (name) {
        case "wifi":
            return !Network.wifiAvailable ? "" : Logic.wifiSummary(Network.wifiEnabled, Network.wifiConnected, Network.wifiSsid);
        case "bluetooth":
            return Logic.bluetoothSummary(Bluetooth.enabled, Bluetooth.pairedDevices);
        case "cellular":
            return !Modem.available ? "" : !Modem.simPresent ? qsTr("No SIM card") : Modem.registered && Modem.operatorName !== "" ? Modem.operatorName : qsTr("No service");
        case "display":
            return qsTr("Brightness %1%").arg(Logic.percent(Display.brightness));
        case "ambience":
            {
                const current = overview.wallpapers ? overview.wallpapers.wallpapers.find(w => w.path === Settings.wallpaperPath) : undefined;
                return current ? current.name : "";
            }
        case "sound":
            return Audio.muted ? qsTr("Muted") : qsTr("Volume %1%").arg(Logic.percent(Audio.volume));
        case "datetime":
            return Logic.zoneCity(Settings.timeZone);
        case "battery":
            return Logic.batterySummary(Power.batteryLevel, Power.isCharging);
        case "storage":
            return storage.totalSpace > 0 ? qsTr("%1 free").arg(storage.availableSpaceString) : "";
        case "security":
            return (Security.hasQuickPIN ? qsTr("PIN set") : qsTr("No PIN")) + (Security.fingerprintAvailable ? " · " + qsTr("Fingerprint") : "");
        case "hiddenapps":
            return Settings.hiddenApps.length > 0 ? qsTr("%n hidden", "", Settings.hiddenApps.length) : "";
        case "appsort":
            return Settings.appGridColumns > 0 ? qsTr("%n columns", "", Settings.appGridColumns) : qsTr("Automatic");
        case "updates":
            return Updates.updateAvailable ? qsTr("Update available") : "";
        case "android":
            return Logic.androidState((AndroidApps.runtime || {}).state) + " · " + qsTr("%n apps", "", AndroidApps.apps.length);
        case "developer":
            return Security.remoteConnection === "on" ? qsTr("Remote connection on") : "";
        case "trackpad":
            return Power.hasTouchKeys || SettingsController.deviceImageId === "unihertz-titan2" ? "" : Logic.trackpadModeTitle(Settings.trackpadMode);
        case "assistkey":
            return Logic.assistKeyActionTitle(Logic.assistKeyAction(Settings.assistKeyPress, Settings.pilotEnabled)) + " · " + Logic.assistKeyActionTitle(Logic.assistKeyAction(Settings.assistKeyHold, Settings.pilotEnabled));
        case "privacyswitch":
            return Logic.privacySwitchSummary(Settings.privacySwitch);
        case "adblock":
            return AdBlocking.available ? Logic.adBlockSummary(AdBlocking.mode, AdBlocking.domains, AdBlocking.updating) : "";
        case "nfc":
            return Settings.nfcEnabled ? qsTr("On") : qsTr("Off");
        case "pilot":
            return Settings.pilotEnabled ? qsTr("On") : qsTr("Off");
        }
        return "";
    }

    StorageInfo {
        id: storage
    }
}
