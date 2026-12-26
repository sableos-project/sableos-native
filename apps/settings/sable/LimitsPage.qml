import QtQuick
import Marathon.Platform 1.0

// What SableOS does not protect against, said plainly. Each line is so today;
// one that is no longer goes.
RowsPage {
    objectName: "limitsPage"
    title: qsTr("What is not protected")
    rows: [
        {
            id: "storage",
            icon: "storage",
            alert: true,
            note: true,
            title: qsTr("A copy of the storage"),
            detail: Security.dataEncryption === "pin" ? qsTr("Your files are encrypted, but a fast computer can guess a 6-digit PIN on a copy of them within hours to days.") : Security.dataEncryption === "open" ? qsTr("Your files are encrypted, but the phone opens them at startup without asking. Set a PIN to lock them.") : qsTr("Your files are not encrypted. Who takes the storage out can read them.")
        },
        {
            id: "system",
            icon: "seal",
            alert: true,
            note: true,
            title: qsTr("A changed system"),
            detail: qsTr("The phone does not check its own system when it starts.")
        },
        {
            id: "sandbox",
            icon: "terminal",
            alert: true,
            note: true,
            title: qsTr("Apps with no sandbox"),
            detail: qsTr("Terminal and system packages can read your files.")
        },
        {
            id: "microphone",
            icon: "microphone",
            alert: true,
            note: true,
            title: qsTr("The microphone in SableOS apps"),
            detail: qsTr("App access shows which apps ask for it, but does not stop them yet. A dot beside the clock shows when it is on. Android apps are stopped.")
        },
        Security.remoteConnection !== "unavailable" ? {
            id: "remote",
            icon: "plugs",
            alert: Security.remoteConnection === "on",
            note: true,
            title: qsTr("Remote connection"),
            detail: Security.remoteConnection === "on" ? qsTr("It is on. Its password also unlocks the phone, and it answers on every network the phone is on.") : qsTr("It is off. When on, its password also unlocks the phone, and it answers on every network the phone is on.")
        } : null].filter(r => r)
}
