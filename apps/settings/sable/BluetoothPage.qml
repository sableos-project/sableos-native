import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0
import "../BluetoothCodecs.js" as Codecs
import "../SettingsLogic.js" as Logic

// What the phone is paired with, and what is around.
RowsPage {
    id: page

    // The state asked for, shown until Bluetooth reaches it (10 s at most).
    property var pending: undefined
    // The paired device being connected or disconnected, until BlueZ reports the new state.
    property string pendingAddress: ""
    property bool pendingConnect: false
    // The controller keeps the pairing dialog's state, including PIN requests from the device.
    readonly property bool dialogWanted: SettingsController.bluetoothDialogVisible && !SettingsController.bluetoothDialogPairing
    readonly property var available: Bluetooth.enabled ? Bluetooth.devices.filter(d => !d.paired) : []
    readonly property int unnamedCount: available.filter(d => !Codecs.isNamed(d)).length
    // Most devices around are other people's, and give no name.
    property bool unnamedShown: false
    readonly property var listed: Codecs.named(available).concat(unnamedShown ? available.filter(d => !Codecs.isNamed(d)) : [])
    readonly property var byAddress: Logic.byKey(available, "address")
    // Devices keep their places as signal strengths update.
    property var order: []

    function icon(device) {
        const kinds = {
            headphones: "headphones",
            headset: "headphones",
            keyboard: "keyboard",
            mouse: "mouse",
            phone: "phone",
            smartphone: "phone",
            computer: "laptop",
            laptop: "laptop",
            monitor: "desktop",
            speaker: "speaker",
            "volume-2": "speaker"
        };
        return kinds[String(device.icon || device.type || "").trim().toLowerCase()] || "bluetooth";
    }

    function turn() {
        if (pending !== undefined)
            return;
        pending = !Bluetooth.enabled;
        turnTimeout.restart();
        Bluetooth.enabled = pending;
    }

    function toggleConnection(device) {
        pendingAddress = device.address;
        pendingConnect = !device.connected;
        pendingTimeout.restart();
        if (device.connected)
            Bluetooth.disconnectDevice(device.address);
        else
            Bluetooth.connectDevice(device.address);
    }

    function showDialog() {
        if (dialogWanted && status === PageStatus.Active)
            pageStack.push(Qt.resolvedUrl("../pages/BluetoothPairDialog.qml"));
    }

    // Scans only while the page is in front, like Jolla Settings.
    function updateScan() {
        const wanted = status === PageStatus.Active && Bluetooth.enabled;
        if (wanted && !Bluetooth.scanning)
            Bluetooth.startScan();
        else if (!wanted && Bluetooth.scanning)
            Bluetooth.stopScan();
    }

    function pairedRow(device) {
        const name = Logic.deviceName(device);
        const busy = device.address === pendingAddress;
        return {
            id: "paired-" + device.address,
            section: qsTr("Paired"),
            icon: icon(device),
            lit: !!device.connected,
            title: name,
            detail: busy ? (pendingConnect ? qsTr("Connecting…") : qsTr("Disconnecting…")) : device.connected ? qsTr("Connected") : qsTr("Not connected"),
            busy: busy,
            leaf: true,
            act: () => page.toggleConnection(device),
            menu: [busy ? null : {
                    icon: device.connected ? "offline" : "link",
                    name: device.connected ? qsTr("Disconnect") : qsTr("Connect"),
                    act: () => page.toggleConnection(device)
                }, device.connected ? {
                    icon: "music",
                    name: qsTr("Codec"),
                    act: () => pageStack.push(Qt.resolvedUrl("../pages/BluetoothCodecPage.qml"), {
                            address: device.address,
                            deviceName: name
                        })
                } : null,
                {
                    icon: "delete",
                    name: qsTr("Remove"),
                    act: () => page.sheet.ask(qsTr("Remove %1?").arg(name), qsTr("Pair it again to use it with this phone."), qsTr("Remove"), () => Bluetooth.unpairDevice(device.address))
                }
            ]
        };
    }

    function aroundRow(address) {
        const device = byAddress[address] || {
            address: address
        };
        return {
            id: "device-" + address,
            section: qsTr("Around you"),
            icon: icon(device),
            title: Logic.deviceName(device),
            detail: qsTr("Press to pair"),
            leaf: true,
            act: () => SettingsController.showBluetoothDialog(device.name || Logic.deviceName(device), address, device.type || "device", "justworks")
        };
    }

    objectName: "bluetoothPage"
    title: qsTr("Bluetooth")
    note: SettingsController.bluetoothDialogPairing ? qsTr("Pairing with %1…").arg(SettingsController.bluetoothDialogName) : Bluetooth.enabled && Bluetooth.scanning ? qsTr("Searching…") : ""
    list.follows: true
    rows: [
        {
            id: "bluetooth",
            icon: "bluetooth",
            title: qsTr("Bluetooth"),
            detail: pending === true ? qsTr("Turning on…") : pending === false ? qsTr("Turning off…") : Bluetooth.enabled ? "" : qsTr("Turn on to pair and connect devices"),
            on: pending !== undefined ? pending : Bluetooth.enabled,
            act: () => page.turn()
        },
        ...(Bluetooth.enabled ? [...Bluetooth.pairedDevices].map(pairedRow) : []), ...order.map(aroundRow), Bluetooth.enabled && order.length === 0 ? {
            id: "none",
            section: qsTr("Around you"),
            icon: "search",
            note: true,
            title: Bluetooth.scanning ? qsTr("Looking for devices…") : qsTr("No devices found"),
            detail: qsTr("Put the other device in pairing mode.")
        } : null, Bluetooth.enabled && (unnamedCount > 0 || unnamedShown) ? {
            id: "unnamed",
            section: qsTr("Around you"),
            icon: "hidden",
            title: qsTr("Show devices without a name"),
            detail: qsTr("%n nearby", "", unnamedCount),
            on: unnamedShown,
            act: on => page.unnamedShown = on
        } : null].filter(r => r)
    more: [Bluetooth.enabled ? {
            icon: Bluetooth.scanning ? "stop" : "refresh",
            name: Bluetooth.scanning ? qsTr("Stop searching") : qsTr("Search for devices"),
            key: "R",
            act: () => Bluetooth.scanning ? Bluetooth.stopScan() : Bluetooth.startScan()
        } : null]

    onListedChanged: {
        const now = listed.map(d => d.address);
        const kept = order.filter(a => now.indexOf(a) >= 0);
        order = kept.concat(now.filter(a => kept.indexOf(a) < 0));
    }
    onDialogWantedChanged: Qt.callLater(showDialog)
    onStatusChanged: {
        updateScan();
        Qt.callLater(showDialog);
    }
    Component.onDestruction: if (Bluetooth.scanning)
        Bluetooth.stopScan()

    Timer {
        id: turnTimeout

        interval: 10000
        onTriggered: {
            const on = page.pending;
            page.pending = undefined;
            Notices.show(on ? qsTr("Bluetooth didn't turn on") : qsTr("Bluetooth didn't turn off"));
        }
    }
    Timer {
        id: pendingTimeout

        interval: 20000
        onTriggered: page.pendingAddress = ""
    }
    Connections {
        target: Bluetooth

        function onEnabledChanged() {
            if (page.pending === Bluetooth.enabled) {
                page.pending = undefined;
                turnTimeout.stop();
            }
            page.updateScan();
        }
        function onPairedDevicesChanged() {
            const device = Bluetooth.pairedDevices.find(d => d.address === page.pendingAddress);
            if (!device || !!device.connected === page.pendingConnect)
                page.pendingAddress = "";
        }
    }
}
