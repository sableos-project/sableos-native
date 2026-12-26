import QtQuick
import MarathonOS.Settings 1.0

// What stands in for Google's services in Android apps (microG).
RowsPage {
    id: page

    readonly property var google: AndroidApps.googleServices || ({})
    readonly property var accounts: google.accounts || []

    objectName: "googlePage"
    title: qsTr("Google services")
    rows: [
        {
            id: "enabled",
            icon: "google",
            title: qsTr("Google services"),
            detail: qsTr("microG, in place of Google's own"),
            on: !!page.google.enabled,
            act: on => AndroidApps.setGoogleServices("enabled", on)
        },
        page.google.enabled ? {
            id: "push",
            icon: "bell",
            title: qsTr("Messages while closed"),
            detail: qsTr("One shared connection to Google"),
            on: !!page.google.push,
            act: on => AndroidApps.setGoogleServices("push", on)
        } : null, page.google.enabled ? {
            id: "account",
            icon: "add-person",
            title: page.accounts.length > 0 ? page.accounts.join(", ") : qsTr("Add a Google account"),
            detail: page.accounts.length > 0 ? qsTr("Press to add another") : qsTr("Only for apps that ask for one"),
            act: () => AndroidApps.openGoogleServices("account")
        } : null, page.google.enabled ? {
            id: "check",
            icon: "done",
            title: qsTr("Check Google services"),
            detail: qsTr("When an app says they are missing"),
            act: () => AndroidApps.openGoogleServices("selfcheck")
        } : null].filter(r => r)

    // The sign-in is an Android window; the account shows on return.
    Connections {
        target: Qt.application

        function onStateChanged() {
            if (Application.state === Qt.ApplicationActive)
                AndroidApps.loadGoogleServices();
        }
    }
}
