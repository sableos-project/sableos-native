import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../SettingsLogic.js" as Logic

// The networks around, and the one in use.
RowsPage {
    id: page

    property bool scanning: false
    // The state asked for, shown until Wi-Fi reaches it (10 s at most).
    property var pending: undefined
    // The controller keeps the password dialog's state; it is shown again after a failed attempt.
    readonly property bool dialogWanted: SettingsController.wifiDialogVisible && !SettingsController.wifiDialogConnecting
    readonly property bool usable: Network.wifiAvailable && Network.wifiEnabled
    readonly property var others: usable ? Network.availableNetworks.filter(n => !(Network.wifiConnected && n.ssid === Network.wifiSsid)) : []
    readonly property var networkBySsid: Logic.byKey(others, "ssid")
    readonly property bool portal: Network.connectivity === "portal"
    readonly property bool noInternet: Network.connectivity === "limited" || Network.connectivity === "none"
    // Networks keep their places while the page is open.
    property var order: []

    function icon(strength) {
        return strength <= 0 ? "wifi-none" : strength <= 33 ? "wifi-low" : strength <= 66 ? "wifi-medium" : "wifi";
    }

    function scan() {
        scanning = true;
        scanTimeout.restart();
        Network.scanWifi();
    }

    function turn() {
        if (pending !== undefined)
            return;
        pending = !Network.wifiEnabled;
        turnTimeout.restart();
        Network.toggleWifi();
    }

    function select(network) {
        if (network.known)
            SettingsController.connectSavedNetwork(network.ssid, network.strength, network.security || "Open", !!network.secured);
        else
            SettingsController.showWifiDialog(network.ssid, network.strength, network.security || "Open", !!network.secured);
    }

    function openNetwork(ssid) {
        pageStack.push(Qt.resolvedUrl("../pages/NetworkPage.qml"), {
            ssid: ssid
        });
    }

    function forget(ssid) {
        sheet.ask(qsTr("Forget %1?").arg(ssid), qsTr("The phone no longer joins it, and its password is removed."), qsTr("Forget"), () => Network.forgetNetwork(ssid));
    }

    function showDialog() {
        if (dialogWanted && status === PageStatus.Active)
            pageStack.push(Qt.resolvedUrl(SettingsController.wifiDialogHidden ? "../pages/HiddenNetworkDialog.qml" : "../pages/WiFiDialog.qml"));
    }

    function currentRow() {
        const ssid = Network.wifiSsid;
        return {
            id: "current",
            section: qsTr("Connected"),
            icon: icon(Network.wifiSignalStrength),
            lit: true,
            title: ssid || qsTr("Connected"),
            detail: (portal ? qsTr("Sign-in required") : noInternet ? qsTr("No internet") : qsTr("Connected")) + ", " + Logic.signalText(Network.wifiSignalStrength),
            act: () => page.portal ? Network.openPortal() : page.openNetwork(Network.wifiSsid),
            menu: [portal ? {
                    icon: "world",
                    name: qsTr("Sign in to network"),
                    act: () => Network.openPortal()
                } : null,
                {
                    icon: "info",
                    name: qsTr("Details"),
                    act: () => page.openNetwork(ssid)
                },
                {
                    icon: "offline",
                    name: qsTr("Disconnect"),
                    act: () => Network.disconnectWifi()
                },
                {
                    icon: "delete",
                    name: qsTr("Forget network"),
                    act: () => page.forget(ssid)
                }
            ]
        };
    }

    function networkRow(ssid) {
        const network = networkBySsid[ssid] || {
            ssid: ssid
        };
        return {
            id: "network-" + ssid,
            section: qsTr("Networks"),
            icon: icon(network.strength || 0),
            title: ssid,
            detail: Logic.networkSubtitle(network).split(" · ").join(", "),
            leaf: true,
            act: () => page.select(network),
            menu: network.known ? [
                {
                    icon: "info",
                    name: qsTr("Details"),
                    act: () => page.openNetwork(ssid)
                },
                {
                    icon: "delete",
                    name: qsTr("Forget network"),
                    act: () => page.forget(ssid)
                }
            ] : []
        };
    }

    objectName: "wifiPage"
    title: qsTr("Wi-Fi")
    note: SettingsController.wifiDialogConnecting ? qsTr("Connecting to %1…").arg(SettingsController.wifiDialogSsid) : usable && scanning ? qsTr("Searching…") : ""
    list.follows: true
    rows: [
        {
            id: "wifi",
            icon: "wifi",
            title: qsTr("Wi-Fi"),
            detail: !Network.wifiAvailable ? qsTr("No Wi-Fi adapter found") : pending === true ? qsTr("Turning on…") : pending === false ? qsTr("Turning off…") : Network.wifiEnabled ? "" : qsTr("Turn on to see networks"),
            on: pending !== undefined ? pending : usable,
            busy: !Network.wifiAvailable,
            act: () => page.turn()
        },
        usable && Network.wifiConnected ? currentRow() : null, ...order.map(networkRow), usable && !scanning && order.length === 0 ? {
            id: "none",
            section: qsTr("Networks"),
            icon: "offline",
            note: true,
            title: qsTr("No networks found"),
            detail: qsTr("Move closer to a router, or press to search again."),
            leaf: true,
            act: () => page.scan()
        } : null].filter(r => r)
    more: [usable ? {
            icon: "refresh",
            name: qsTr("Search again"),
            key: "R",
            act: () => page.scan()
        } : null, usable ? {
            icon: "add",
            name: qsTr("Add network"),
            key: "A",
            act: () => SettingsController.showHiddenNetworkDialog()
        } : null,
        {
            icon: "list",
            name: qsTr("Saved networks"),
            key: "S",
            act: () => pageStack.push(Qt.resolvedUrl("SavedNetworksPage.qml"))
        }
    ]

    onOthersChanged: {
        const now = others.map(n => n.ssid);
        const kept = order.filter(ssid => now.indexOf(ssid) >= 0);
        order = kept.concat(now.filter((ssid, i) => kept.indexOf(ssid) < 0 && now.indexOf(ssid) === i));
    }
    onDialogWantedChanged: Qt.callLater(showDialog)
    onStatusChanged: Qt.callLater(showDialog)
    Component.onCompleted: if (usable)
        scan()

    Timer {
        id: scanTimeout

        interval: 15000
        onTriggered: page.scanning = false
    }
    Timer {
        id: turnTimeout

        interval: 10000
        onTriggered: {
            const on = page.pending;
            page.pending = undefined;
            Notices.show(on ? qsTr("Wi-Fi didn't turn on") : qsTr("Wi-Fi didn't turn off"));
        }
    }
    Connections {
        target: Network

        function onAvailableNetworksChanged() {
            page.scanning = false;
        }
        function onWifiEnabledChanged() {
            if (page.pending === Network.wifiEnabled) {
                page.pending = undefined;
                turnTimeout.stop();
            }
            if (Network.wifiEnabled)
                page.scan();
        }
    }
}
