pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import Sailfish.Silica 1.0 as Silica

// SableOS's first setup: dashes for how far along, a title, and Back and
// Next. The language, the two SIMs and the keys are drawn here; Wi-Fi, the
// PIN, the fingerprint and the text size are Marathon's own setup pages,
// given by MarathonShell.qml.
FocusScope {
    id: root

    objectName: "sableSetup"

    property Component onlinePage
    property Component passcodePage
    property Component fingerprintPage
    property Component sizePage

    // Fixed at the start: a PIN set on the way must not drop its own step.
    property bool asksPasscode: true
    property string pin: ""
    readonly property var steps: ["language", Network.wifiAvailable ? "online" : "", Modem.sims.length > 1 ? "sims" : "", asksPasscode ? "passcode" : "", asksPasscode && Security.hasFingerprintReader ? "fingerprint" : "", "size", "keys"].filter(s => s !== "")
    property string step: "language"
    readonly property int at: Math.max(0, steps.indexOf(step))
    readonly property bool own: step === "language" || step === "sims" || step === "keys"

    signal setupComplete

    function next() {
        // A fingerprint needs the PIN this run set.
        let to = at + 1;
        if (steps[to] === "fingerprint" && pin === "")
            ++to;
        if (to < steps.length)
            step = steps[to];
        else
            finish();
    }

    function back() {
        const page = borrowed.item;
        if (page && typeof page.handleBack === "function" && page.handleBack())
            return;
        let to = at - 1;
        // A PIN once set is not set again.
        while (to > 0 && ((steps[to] === "passcode" && Security.hasQuickPIN) || (steps[to] === "fingerprint" && pin === "")))
            --to;
        if (to >= 0)
            step = steps[to];
    }

    function finish() {
        setupComplete();
        SettingsManagerCpp.firstRunComplete = true;
    }

    anchors.fill: parent
    focus: true
    Component.onCompleted: {
        asksPasscode = !Security.hasQuickPIN;
        forceActiveFocus();
    }
    onStepChanged: forceActiveFocus()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Back || event.key === Qt.Key_Backspace) {
            back();
        } else if (own && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            if (!event.isAutoRepeat)
                next();
        } else if (step === "language" && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
            const codes = SettingsManagerCpp.availableLanguages.map(l => l.code);
            const i = Math.max(0, Math.min(codes.length - 1, Math.max(0, codes.indexOf(SettingsManagerCpp.language)) + (event.key === Qt.Key_Up ? -1 : 1)));
            SettingsManagerCpp.language = codes[i];
            languages.positionViewAtIndex(i, ListView.Contain);
        } else {
            return;
        }
        event.accepted = true;
    }

    Rectangle {
        anchors.fill: parent
        color: SableLook.black
    }
    // Nothing behind is touched.
    MouseArea {
        anchors.fill: parent
    }

    component Words: Text {
        color: SableLook.ink
        font.family: Silica.Theme.fontFamily
        font.pixelSize: SableLook.dp(18)
        elide: Text.ElideRight
    }

    component Choice: MouseArea {
        id: choice

        property string label
        property bool main

        height: SableLook.dp(48)
        Accessible.role: Accessible.Button
        Accessible.name: label
        Accessible.onPressAction: clicked(null)

        Rectangle {
            anchors.fill: parent
            color: choice.main ? SableLook.accent : choice.pressed ? SableLook.line : "transparent"
            border.width: choice.main ? 0 : SableLook.hairline
            border.color: SableLook.outline
        }
        Words {
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - SableLook.dp(8))
            text: choice.label
            color: choice.main ? SableLook.black : SableLook.ink
            font.pixelSize: SableLook.dp(16)
            font.weight: choice.main ? Font.DemiBold : Font.Normal
        }
    }

    Item {
        id: head

        y: Constants.statusBarHeight
        x: SableLook.dp(20)
        width: parent.width - 2 * x
        height: SableLook.dp(34)

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: SableLook.dp(4)

            Repeater {
                model: root.steps.length

                Rectangle {
                    required property int index

                    width: SableLook.dp(26)
                    height: SableLook.dp(3)
                    color: index <= root.at ? SableLook.accent : SableLook.line
                }
            }
        }
        Words {
            objectName: "setupCount"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("%1 of %2").arg(root.at + 1).arg(root.steps.length)
            color: SableLook.muted
            font.pixelSize: SableLook.dp(14)
        }
    }

    // Marathon's own pages, with a way back under them.
    Item {
        anchors.top: head.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        visible: !root.own

        Loader {
            id: borrowed

            objectName: "setupBorrowed"
            anchors.top: parent.top
            anchors.bottom: under.top
            width: parent.width
            active: !root.own
            sourceComponent: root.step === "online" ? root.onlinePage : root.step === "passcode" ? root.passcodePage : root.step === "fingerprint" ? root.fingerprintPage : root.step === "size" ? root.sizePage : null
            onLoaded: if (root.step === "fingerprint")
                item.pin = root.pin
        }
        Connections {
            function onDone() {
                if (root.step === "passcode")
                    root.pin = borrowed.item.enteredPin;
                // Not while the page that says so is still at work.
                Qt.callLater(root.next);
            }

            target: borrowed.item
            ignoreUnknownSignals: true
        }
        Choice {
            id: under

            objectName: "setupBackUnder"
            anchors.bottom: parent.bottom
            anchors.bottomMargin: SableLook.dp(8)
            x: SableLook.dp(20)
            width: parent.width - 2 * x
            height: SableLook.dp(40)
            label: qsTr("Back")
            onClicked: root.back()
        }
    }

    Column {
        id: title

        anchors.top: head.bottom
        anchors.topMargin: SableLook.dp(8)
        x: SableLook.dp(20)
        width: parent.width - 2 * x
        visible: root.own

        Words {
            objectName: "setupTitle"
            width: parent.width
            text: root.step === "language" ? qsTr("Welcome to SableOS") : root.step === "sims" ? qsTr("Two SIMs found") : qsTr("Your phone is ready")
            font.family: Silica.Theme.fontFamilyHeading
            font.pixelSize: SableLook.dp(24)
            font.weight: Font.Light
        }
        Words {
            width: parent.width
            text: root.step === "language" ? qsTr("Choose your language to begin.") : root.step === "sims" ? qsTr("Choose what each one does.") : qsTr("Four keys worth knowing.")
            color: SableLook.muted
            font.pixelSize: SableLook.dp(15)
        }
    }

    Item {
        id: body

        anchors.top: title.bottom
        anchors.topMargin: SableLook.dp(8)
        anchors.bottom: buttons.top
        anchors.bottomMargin: SableLook.dp(8)
        width: parent.width
        visible: root.own
        clip: true

        ListView {
            id: languages

            objectName: "setupLanguages"
            anchors.fill: parent
            visible: root.step === "language"
            model: SettingsManagerCpp.availableLanguages

            delegate: MouseArea {
                id: language

                required property var modelData
                readonly property bool chosen: modelData.code === SettingsManagerCpp.language

                objectName: "setup-" + modelData.code
                width: ListView.view.width
                height: SableLook.dp(48)
                Accessible.role: Accessible.RadioButton
                Accessible.name: modelData.nativeName
                Accessible.checked: chosen
                Accessible.onPressAction: clicked(null)
                onClicked: SettingsManagerCpp.language = modelData.code

                Rectangle {
                    anchors.fill: parent
                    color: "transparent"
                    border.width: language.chosen ? 2 * SableLook.hairline : 0
                    border.color: SableLook.accent
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: SableLook.hairline
                    color: SableLook.line
                }
                Words {
                    x: SableLook.dp(20)
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - SableLook.dp(64)
                    text: language.modelData.nativeName
                }
                GlyphIcon {
                    anchors.right: parent.right
                    anchors.rightMargin: SableLook.dp(20)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: language.chosen
                    name: "check"
                    size: SableLook.dp(20)
                    color: SableLook.accent
                }
            }
        }

        Flickable {
            anchors.fill: parent
            visible: root.step === "sims"
            contentHeight: simColumn.height

            Column {
                id: simColumn

                width: parent.width
                spacing: SableLook.dp(2)

                Repeater {
                    model: Modem.sims

                    Item {
                        id: simRow

                        required property var modelData

                        objectName: "setupSim" + modelData.slot
                        width: simColumn.width
                        height: SableLook.dp(44)

                        Words {
                            id: slotNumber

                            x: SableLook.dp(20)
                            anchors.verticalCenter: parent.verticalCenter
                            text: simRow.modelData.slot
                        }
                        Column {
                            anchors.left: slotNumber.right
                            anchors.leftMargin: SableLook.dp(16)
                            anchors.right: parent.right
                            anchors.rightMargin: SableLook.dp(20)
                            anchors.verticalCenter: parent.verticalCenter

                            TextInput {
                                id: simName

                                objectName: "setupSimName" + simRow.modelData.slot
                                width: parent.width
                                text: simRow.modelData.name || qsTr("SIM %1").arg(simRow.modelData.slot)
                                color: SableLook.ink
                                font.family: Silica.Theme.fontFamily
                                font.pixelSize: SableLook.dp(18)
                                maximumLength: 24
                                selectByMouse: true
                                Accessible.name: qsTr("Name of SIM %1").arg(simRow.modelData.slot)
                                onActiveFocusChanged: if (activeFocus)
                                    selectAll()
                                // Enter ends the name; it is not Next.
                                Keys.onPressed: event => {
                                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                        simName.focus = false;
                                        root.forceActiveFocus();
                                        event.accepted = true;
                                    }
                                }
                                onEditingFinished: {
                                    if (text.trim() !== "" && text !== qsTr("SIM %1").arg(simRow.modelData.slot))
                                        Modem.setSimLabel(simRow.modelData.slot, text.trim(), simRow.modelData.color || simRow.modelData.slot);
                                }
                            }
                            Words {
                                width: parent.width
                                text: simRow.modelData.operator
                                color: SableLook.muted
                                font.pixelSize: SableLook.dp(13)
                            }
                        }
                    }
                }

                Repeater {
                    model: [
                        {
                            "kind": "calls",
                            "name": qsTr("Calls"),
                            "now": Modem.callsSim,
                            "ask": true
                        },
                        {
                            "kind": "data",
                            "name": qsTr("Data"),
                            "now": Modem.dataSim,
                            "ask": false
                        }
                    ]

                    Item {
                        id: use

                        required property var modelData
                        readonly property var choices: Modem.sims.map(s => ({
                                    "slot": s.slot,
                                    "name": s.name || qsTr("SIM %1").arg(s.slot)
                                })).concat(modelData.ask ? [
                            {
                                "slot": 0,
                                "name": qsTr("Ask")
                            }
                        ] : [])

                        width: simColumn.width
                        height: SableLook.dp(40)

                        Words {
                            x: SableLook.dp(20)
                            anchors.verticalCenter: parent.verticalCenter
                            text: use.modelData.name
                            color: SableLook.muted
                            font.pixelSize: SableLook.dp(15)
                        }
                        Row {
                            x: SableLook.dp(80)
                            width: parent.width - x - SableLook.dp(20)
                            height: parent.height

                            Repeater {
                                model: use.choices

                                Choice {
                                    required property var modelData

                                    objectName: "setup-" + use.modelData.kind + modelData.slot
                                    width: parent.width / use.choices.length
                                    height: parent.height
                                    label: modelData.name
                                    main: use.modelData.now === modelData.slot
                                    onClicked: Modem.setSimFor(use.modelData.kind, modelData.slot)
                                }
                            }
                        }
                    }
                }
            }
        }

        Column {
            x: SableLook.dp(20)
            width: parent.width - 2 * x
            visible: root.step === "keys"
            spacing: SableLook.dp(10)

            Repeater {
                model: [[qsTr("Menu"), qsTr("Everything you can do here")], [qsTr("Hold"), qsTr("On any item: its own actions")], [qsTr("T B"), qsTr("Top or bottom of a list")], [qsTr("A to Z"), qsTr("On Home: start typing to search")]]

                Item {
                    id: hint

                    required property var modelData

                    width: parent.width
                    height: SableLook.dp(34)

                    Rectangle {
                        width: SableLook.dp(58)
                        height: parent.height
                        color: "transparent"
                        border.width: SableLook.hairline
                        border.color: SableLook.outline

                        Words {
                            anchors.centerIn: parent
                            text: hint.modelData[0]
                            font.pixelSize: SableLook.dp(14)
                        }
                    }
                    Words {
                        x: SableLook.dp(72)
                        width: parent.width - x
                        anchors.verticalCenter: parent.verticalCenter
                        text: hint.modelData[1]
                        font.pixelSize: SableLook.dp(15)
                    }
                }
            }
        }
    }

    Row {
        id: buttons

        anchors.bottom: parent.bottom
        anchors.bottomMargin: SableLook.dp(12)
        x: SableLook.dp(20)
        width: parent.width - 2 * x
        height: SableLook.dp(48)
        spacing: SableLook.dp(12)
        visible: root.own

        Choice {
            objectName: "setupBack"
            width: visible ? (parent.width - parent.spacing) / 2 : 0
            visible: root.at > 0
            label: qsTr("Back")
            onClicked: root.back()
        }
        Choice {
            objectName: "setupNext"
            width: root.at > 0 ? (parent.width - parent.spacing) / 2 : parent.width
            main: true
            label: root.step === "keys" ? qsTr("Start") : qsTr("Next")
            onClicked: root.next()
        }
    }
}
