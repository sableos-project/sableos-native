import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0

// Every Wi-Fi network this phone remembers, in range or not.
RowsPage {
    id: page

    property var networks: []

    function forget(ssid) {
        sheet.ask(qsTr("Forget %1?").arg(ssid), qsTr("The phone no longer joins it, and its password is removed."), qsTr("Forget"), () => {
            Network.forgetNetwork(ssid);
            networks = networks.filter(n => n.ssid !== ssid);
        });
    }

    objectName: "savedNetworksPage"
    title: qsTr("Saved networks")
    emptyTitle: qsTr("No saved networks")
    rows: networks.map(n => {
        const used = Network.wifiConnected && n.ssid === Network.wifiSsid;
        return {
            id: "saved-" + n.ssid,
            icon: "wifi",
            lit: used,
            title: n.ssid,
            detail: used ? qsTr("Connected") : "",
            act: () => pageStack.push(Qt.resolvedUrl("../pages/NetworkPage.qml"), {
                    ssid: n.ssid
                }),
            menu: [
                {
                    icon: "delete",
                    name: qsTr("Forget network"),
                    act: () => page.forget(n.ssid)
                }
            ]
        };
    })

    onStatusChanged: if (status === PageStatus.Active)
        networks = [...Network.savedNetworks()]
}
