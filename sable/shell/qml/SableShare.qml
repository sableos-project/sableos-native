pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import Sailfish.Silica 1.0 as Silica

// Share and "Open with" as a panel at the right: what is shared, and a row
// for each app that takes it, or for each Bluetooth device. Lies in Marathon's
// ShareSheet, which knows the request and hands it over.
FocusScope {
    id: root

    objectName: "sableShare"

    // The ShareSheet around this.
    required property var sheet
    // Still sliding out.
    readonly property bool leaving: panel.x < width
    readonly property var rows: {
        if (!sheet.pickingDevice)
            return sheet.targets.map(t => ({
                        "name": "shareTarget-" + t.id,
                        "id": t.id,
                        "label": t.action || t.name,
                        "detail": "",
                        "glyph": t.glyph || "",
                        "icon": t.icon || ""
                    }));
        const list = [];
        if (!BluetoothManagerCpp.enabled) {
            list.push({
                "name": "shareBluetoothOn",
                "id": "on",
                "label": qsTr("Turn on Bluetooth"),
                "detail": "",
                "glyph": "bluetooth",
                "icon": ""
            });
            return list;
        }
        for (const d of sheet.devices)
            list.push({
                "name": "shareDevice-" + d.address,
                "id": "bluetooth:" + d.address,
                "label": d.alias || d.name || d.address,
                "detail": d.connected ? qsTr("Connected") : "",
                "glyph": d.icon || "bluetooth",
                "icon": ""
            });
        list.push({
            "name": "sharePairDevice",
            "id": "pair",
            "label": qsTr("Pair a device"),
            "detail": "",
            "glyph": "plus",
            "icon": ""
        });
        return list;
    }

    function choose(row) {
        if (row.id === "on") {
            BluetoothManagerCpp.enabled = true;
        } else if (row.id === "pair") {
            sheet.pairing = true;
            sheet.close(false);
            sheet.pairRequested();
        } else if (row.id === "bluetooth") {
            sheet.pickingDevice = true;
        } else {
            sheet.close(false);
            sheet.chosen(row.id);
        }
    }

    function reset() {
        list.currentIndex = 0;
        list.keyed = false;
        if (sheet.shown)
            list.forceActiveFocus();
    }

    function preview() {
        const request = sheet.request;
        if (!request)
            return "";
        if (request.text)
            return request.text;
        return request.count > 1 ? qsTr("%n items", "", request.count) : "";
    }

    anchors.fill: parent
    Component.onCompleted: reset()

    Connections {
        function onShownChanged() {
            root.reset();
        }
        function onPickingDeviceChanged() {
            root.reset();
        }

        target: root.sheet
    }

    Rectangle {
        anchors.fill: parent
        color: SableLook.black
        opacity: root.sheet.shown ? 0.6 : 0

        MouseArea {
            anchors.fill: parent
            enabled: root.sheet.shown
            onClicked: root.sheet.close(true)
        }
    }

    Rectangle {
        id: panel

        objectName: "sableSharePanel"
        y: Constants.statusBarHeight
        x: root.sheet.shown ? parent.width - width : parent.width
        width: Math.round(parent.width * 0.75)
        height: parent.height - y - Constants.safeAreaBottom
        color: SableLook.raised
        clip: true

        Behavior on x {
            NumberAnimation {
                duration: root.sheet.shown ? MMotion.durationFor("sheet") : MMotion.exitDurationFor("sheet")
                easing.type: Easing.OutCubic
            }
        }

        // A press on the panel is not one beside it.
        MouseArea {
            anchors.fill: parent
        }
        Rectangle {
            width: SableLook.hairline
            height: parent.height
            color: SableLook.outline
        }

        Item {
            id: header

            width: parent.width
            height: Math.max(SableLook.dp(64), words.height + SableLook.dp(20))

            Image {
                id: picture

                objectName: "sharePreviewImage"
                x: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                width: visible ? SableLook.dp(40) : 0
                height: SableLook.dp(40)
                fillMode: Image.PreserveAspectCrop
                sourceSize.width: SableLook.dp(40)
                sourceSize.height: SableLook.dp(40)
                asynchronous: true
                source: root.sheet.request && root.sheet.request.image ? root.sheet.request.image : ""
                visible: source.toString() !== ""
            }
            Column {
                id: words

                anchors.left: picture.right
                anchors.leftMargin: picture.visible ? SableLook.dp(12) : 0
                anchors.right: parent.right
                anchors.rightMargin: SableLook.dp(16)
                anchors.verticalCenter: parent.verticalCenter

                Text {
                    objectName: "shareTitle"
                    width: parent.width
                    text: root.sheet.pickingDevice ? qsTr("Send with Bluetooth") : root.sheet.request && root.sheet.request.title ? root.sheet.request.title : qsTr("Share")
                    elide: Text.ElideRight
                    color: SableLook.ink
                    font.family: Silica.Theme.fontFamily
                    font.pixelSize: SableLook.dp(17)
                }
                Text {
                    objectName: "sharePreviewText"
                    width: parent.width
                    visible: text !== ""
                    text: root.preview()
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    color: SableLook.muted
                    font.family: Silica.Theme.fontFamily
                    font.pixelSize: SableLook.dp(13)
                }
            }
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: SableLook.hairline
                color: SableLook.line
            }
        }

        Text {
            objectName: "shareNoTargets"
            anchors.top: header.bottom
            width: parent.width
            topPadding: SableLook.dp(20)
            horizontalAlignment: Text.AlignHCenter
            visible: !root.sheet.pickingDevice && root.sheet.targets.length === 0
            text: qsTr("No app can take this")
            color: SableLook.muted
            font.family: Silica.Theme.fontFamily
            font.pixelSize: SableLook.dp(15)
        }

        ListView {
            id: list

            // Shown once a key is used.
            property bool keyed: false

            objectName: "shareList"
            anchors.top: header.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true
            model: root.rows
            keyNavigationEnabled: false
            boundsBehavior: Flickable.StopAtBounds

            Keys.onUpPressed: {
                keyed = true;
                decrementCurrentIndex();
            }
            Keys.onDownPressed: {
                keyed = true;
                incrementCurrentIndex();
            }
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Select) {
                    if (!event.isAutoRepeat && currentIndex >= 0 && currentIndex < root.rows.length)
                        root.choose(root.rows[currentIndex]);
                    event.accepted = true;
                }
            }

            delegate: MouseArea {
                id: row

                required property var modelData
                required property int index

                objectName: modelData.name
                width: ListView.view.width
                height: SableLook.dp(52)
                Accessible.role: Accessible.Button
                Accessible.name: modelData.label
                Accessible.onPressAction: root.choose(modelData)
                onClicked: root.choose(modelData)

                Rectangle {
                    anchors.fill: parent
                    color: row.pressed ? SableLook.line : "transparent"
                    border.width: list.keyed && list.currentIndex === row.index ? 2 * SableLook.hairline : 0
                    border.color: SableLook.accent
                }
                Item {
                    id: lead

                    x: SableLook.dp(16)
                    anchors.verticalCenter: parent.verticalCenter
                    width: SableLook.dp(24)
                    height: width

                    GlyphIcon {
                        anchors.centerIn: parent
                        visible: row.modelData.glyph !== ""
                        name: row.modelData.glyph
                        size: SableLook.dp(22)
                        color: SableLook.ink
                    }
                    MAppIcon {
                        anchors.fill: parent
                        size: parent.width
                        visible: row.modelData.glyph === "" && row.modelData.icon.indexOf("data:") !== 0
                        source: visible ? row.modelData.icon : ""
                    }
                    // An Android app's icon comes as a data: URI.
                    Image {
                        anchors.fill: parent
                        visible: row.modelData.icon.indexOf("data:") === 0
                        source: visible ? row.modelData.icon : ""
                        sourceSize.width: width
                        sourceSize.height: height
                    }
                }
                Column {
                    anchors.left: lead.right
                    anchors.leftMargin: SableLook.dp(16)
                    anchors.right: parent.right
                    anchors.rightMargin: SableLook.dp(16)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                        width: parent.width
                        text: row.modelData.label
                        elide: Text.ElideRight
                        color: SableLook.ink
                        font.family: Silica.Theme.fontFamily
                        font.pixelSize: SableLook.dp(16)
                    }
                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: row.modelData.detail
                        color: SableLook.muted
                        font.family: Silica.Theme.fontFamily
                        font.pixelSize: SableLook.dp(13)
                    }
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: SableLook.hairline
                    color: SableLook.line
                }
            }
        }
    }
}
