pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "sable/ui"
import "sable/ui/Look.js" as Look

// What an Android app can do: where it came from, what it may use, what it
// leaves open, the trackers in it, and what changed since the last look.
// Only to read.
SablePage {
    id: page

    property var app
    property var entry
    property var found: null
    property string refusal

    // Android's permissions in plain words, the weightiest first.
    readonly property var uses: [[qsTr("Location"), ["ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "ACCESS_BACKGROUND_LOCATION"]], [qsTr("Microphone"), ["RECORD_AUDIO"]], [qsTr("Camera"), ["CAMERA"]], [qsTr("Contacts"), ["READ_CONTACTS", "WRITE_CONTACTS", "GET_ACCOUNTS"]], [qsTr("Text messages"), ["READ_SMS", "SEND_SMS", "RECEIVE_SMS", "RECEIVE_MMS", "RECEIVE_WAP_PUSH"]], [qsTr("Calls and call list"), ["READ_CALL_LOG", "WRITE_CALL_LOG", "CALL_PHONE", "READ_PHONE_STATE", "READ_PHONE_NUMBERS", "ANSWER_PHONE_CALLS", "PROCESS_OUTGOING_CALLS"]], [qsTr("Calendar"), ["READ_CALENDAR", "WRITE_CALENDAR"]], [qsTr("Photos, music and files"), ["READ_MEDIA_IMAGES", "READ_MEDIA_VIDEO", "READ_MEDIA_AUDIO", "READ_MEDIA_VISUAL_USER_SELECTED", "READ_EXTERNAL_STORAGE", "WRITE_EXTERNAL_STORAGE", "MANAGE_EXTERNAL_STORAGE"]], [qsTr("Body sensors and activity"), ["BODY_SENSORS", "BODY_SENSORS_BACKGROUND", "ACTIVITY_RECOGNITION"]], [qsTr("Devices nearby"), ["BLUETOOTH_CONNECT", "BLUETOOTH_SCAN", "BLUETOOTH_ADVERTISE", "NEARBY_WIFI_DEVICES", "UWB_RANGING"]], [qsTr("Drawing over other apps"), ["SYSTEM_ALERT_WINDOW"]], [qsTr("Installing other apps"), ["REQUEST_INSTALL_PACKAGES"]], [qsTr("Seeing which apps you have"), ["QUERY_ALL_PACKAGES"]], [qsTr("Notifications"), ["POST_NOTIFICATIONS"]], [qsTr("Starting with Android"), ["RECEIVE_BOOT_COMPLETED"]], [qsTr("Internet"), ["INTERNET"]]]
    // Allowed on a page of Android's settings, not by its question, so its
    // record does not tell.
    readonly property var elsewhere: ["SYSTEM_ALERT_WINDOW", "REQUEST_INSTALL_PACKAGES", "MANAGE_EXTERNAL_STORAGE"]
    readonly property var powers: ({
            accessibility: qsTr("Reading and pressing the screen for you"),
            admin: qsTr("Managing this phone"),
            notifications: qsTr("Reading notifications"),
            vpn: qsTr("Carrying all network traffic (VPN)"),
            keyboard: qsTr("Being the keyboard"),
            autofill: qsTr("Filling in passwords")
        })
    readonly property var stores: ({
            "com.aurora.store": "Aurora Store",
            "org.fdroid.fdroid": "F-Droid",
            "com.android.vending": "Google Play",
            "org.marathonos.deckard.bridge": qsTr("this phone's store")
        })
    readonly property var rows: found ? _rows(found) : []

    objectName: "securityPage"

    // The Android that an app was made for, by its number for programs.
    function android(level) {
        const names = {
            26: "8",
            27: "8.1",
            28: "9",
            29: "10",
            30: "11",
            31: "12",
            32: "12L"
        };
        return level > 32 ? String(level - 20) : names[level] || qsTr("7 or older");
    }
    // "android.permission.CAMERA" as "Camera", or its own last word.
    function permission(name) {
        const last = name.split(".").pop();
        const use = uses.find(u => u[1].includes(last));
        return use ? use[0] : last.toLowerCase().replace(/_/g, " ");
    }
    function part(what) {
        return what.split(".").pop();
    }
    function change(c) {
        switch (c.kind) {
        case "signer":
            return qsTr("Signed by someone else than before");
        case "power":
            return qsTr("New: %1").arg(powers[c.what] || c.what);
        case "no-power":
            return qsTr("No longer: %1").arg(powers[c.what] || c.what);
        case "tracker":
            return qsTr("New tracker: %1").arg(c.what);
        case "no-tracker":
            return qsTr("Tracker gone: %1").arg(c.what);
        case "permission":
            return qsTr("Now asks for: %1").arg(permission(c.what));
        case "no-permission":
            return qsTr("No longer asks for: %1").arg(permission(c.what));
        case "exposed":
            return qsTr("Now open to other apps: %1").arg(part(c.what));
        case "no-exposed":
            return qsTr("No longer open to other apps: %1").arg(part(c.what));
        case "target":
            return qsTr("Made for an older Android: %1").arg(android(Number(c.what)));
        case "version":
            return qsTr("Updated to %1").arg(c.what);
        }
        return c.what;
    }
    function _rows(f) {
        const all = [];
        const say = (group, title, detail, warn) => all.push({
                group: group,
                title: title,
                detail: detail || "",
                warn: warn === true
            });
        const about = qsTr("About"), can = qsTr("What it can use"), more = qsTr("If you turn it on"), open = qsTr("Open to other apps"), trackers = qsTr("Trackers"), changed = qsTr("Changed since you first looked");
        say(about, f.installer ? qsTr("Installed by %1").arg(stores[f.installer] || f.installer) : qsTr("Installed from a file"), qsTr("Version %1, made for Android %2").arg(f.version).arg(android(f.target)));
        say(about, f.signer_name ? qsTr("Signed by %1").arg(f.signer_name) : f.signer ? qsTr("Signed, without a name") : qsTr("Signed the old way"), f.signer ? f.signer.slice(0, 32).toUpperCase().match(/.{4}/g).join(" ") : qsTr("Its signer is not read"), f.signer_name === "Android Debug");
        const names = f.permissions.map(p => p.split(".").pop());
        const granted = f.granted.map(p => p.split(".").pop());
        let known = 0;
        for (const [title, wanted] of uses) {
            const asked = wanted.filter(w => names.includes(w));
            if (asked.length === 0)
                continue;
            known += asked.length;
            const allowed = asked.some(w => granted.includes(w));
            say(can, title, allowed ? qsTr("Allowed") : asked.every(w => elsewhere.includes(w)) ? qsTr("Only if you allow it in Android's settings") : qsTr("Not allowed"), allowed);
        }
        if (names.length > known)
            say(can, qsTr("Smaller permissions: %1").arg(names.length - known), qsTr("Such as vibrating or keeping the phone awake"));
        else if (known === 0)
            say(can, qsTr("Nothing beyond its own files"));
        for (const power of f.powers)
            say(more, powers[power] || power);
        const kinds = [["activity", qsTr("Screens")], ["service", qsTr("Services")], ["receiver", qsTr("Receivers of messages")], ["provider", qsTr("Data")]];
        for (const [kind, title] of kinds) {
            const parts = f.exposed.filter(e => e.startsWith(kind + " ")).map(part);
            if (parts.length > 0)
                say(open, title + ": " + parts.length, parts.join(", "));
        }
        if (f.exposed.length === 0)
            say(open, qsTr("Nothing"));
        for (const tracker of f.trackers)
            say(trackers, tracker, qsTr("Its code is in the app"), true);
        if (f.trackers.length === 0)
            say(trackers, qsTr("None found"), qsTr("Of %1 known ones. Others are not seen.").arg(f.known_trackers));
        for (const c of f.changes)
            say(changed, change(c), Format.formatDate(new Date(c.at * 1000), Formatter.DateMedium), ["signer", "power", "tracker"].includes(c.kind));
        if (f.changes.length === 0)
            say(changed, f.first ? qsTr("This is the first look") : qsTr("Nothing"), f.first ? qsTr("Later ones show here what an update changed") : "");
        return all;
    }

    function look() {
        found = null;
        refusal = "";
        app.inspector.ask("Look", "s", [entry.id], json => {
            const answer = JSON.parse(json);
            if (answer.error === "asleep")
                page.refusal = qsTr("Android is not running. Open %1 once, then look again.").arg(page.entry.name);
            else if (answer.error)
                page.refusal = qsTr("Its files could not be read.");
            else
                page.found = answer;
        }, () => page.refusal = qsTr("Its files could not be read."));
    }

    Component.onCompleted: look()
    onRowsChanged: if (rows.length > 0)
        Qt.callLater(focusFirst)

    function focusFirst() {
        list.currentIndex = 0;
        list.forceActiveFocus();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    keyed: event => {
        if (refusal !== "" && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            look();
            return true;
        }
        return false;
    }

    // Vault locked, with the phone or from elsewhere.
    Connections {
        target: page.app

        function onOpenChanged() {
            if (!page.app.open)
                pageStack.pop(pageStack.find(p => p.objectName === "vaultPage"), PageStackAction.Immediate);
        }
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.entry.name
        note: qsTr("App security")
    }
    EmptyNote {
        objectName: "note"
        anchors.centerIn: parent
        width: parent.width - 64 * page.u
        u: page.u
        visible: !page.found
        title: page.refusal === "" ? qsTr("Looking into the app") : qsTr("Not now")
        text: page.refusal === "" ? "" : page.refusal + " " + qsTr("Enter tries again.")
    }
    SilicaListView {
        id: list

        objectName: "facts"
        anchors {
            top: title.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        model: page.rows
        section.property: "group"
        section.delegate: ListHeading {
            required property string section

            width: list.width
            u: page.u
            text: section
        }
        delegate: ListRow {
            required property var modelData

            objectName: "fact"
            width: list.width
            contentHeight: (modelData.detail ? 56 : 44) * u
            u: page.u
            title: modelData.title
            detail: modelData.detail
            detailColor: modelData.warn ? Look.accent : Look.muted
        }
    }
}
