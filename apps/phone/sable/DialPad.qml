pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Platform 1.0
import "../Phone.js" as Phone
import "People.js" as People
import "ui"
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed
import "ui/Sims.js" as Sims

// The number being dialled, the people it may be, and the keypad. On the
// keyboard the letters type the signs printed on them, without Alt.
FocusScope {
    id: pad

    property real u: 1
    property var desk
    readonly property var phone: desk.host
    readonly property string number: phone.dialedNumber
    readonly property bool wide: width > height
    readonly property bool canCall: number !== "" && (Telephony.hasModem || Phone.isEmergency(number))
    readonly property string last: Phone.lastOutgoing(phone.callHistory)
    // With two SIMs, the one to call with: the one the rules give this number
    // until the button beside Call picks the other; 0 to be asked.
    readonly property bool twoSims: Telephony.sims.length > 1 && !Phone.isEmergency(number)
    property int otherSim: 0
    readonly property int sim: otherSim || desk.simFor(number)
    readonly property var found: People.dialMatches(desk.contacts, number, wide ? 2 : 3)

    onNumberChanged: if (number === "")
        otherSim = 0

    signal menuRequested

    function type(text) {
        phone.dialedNumber = number + text;
    }

    function backspace() {
        phone.dialedNumber = number.slice(0, -1);
    }

    // With nothing dialled, the last number comes back; again calls it.
    function call() {
        if (canCall)
            phone.call(number, twoSims ? sim : 0);
        else if (number === "" && last !== "")
            phone.dialedNumber = last;
    }

    // A key held: 0 is +, 1 is voicemail.
    function hold(sign) {
        if (sign === "0" && number.endsWith("0"))
            phone.dialedNumber = number.slice(0, -1) + "+";
        else if (sign === "1" && number === "1") {
            phone.dialedNumber = "";
            desk.callVoicemail();
        }
    }

    function key(event) {
        if (event.modifiers & Qt.ControlModifier)
            return false;
        const sign = Printed.dialKey(event.text);
        if (sign !== "") {
            if (event.isAutoRepeat)
                hold(sign);
            else
                type(sign);
            return true;
        }
        switch (event.key) {
        case Qt.Key_Backspace:
            backspace();
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (!event.isAutoRepeat)
                call();
            return true;
        }
        return false;
    }

    Item {
        id: side

        width: pad.wide ? parent.width - grid.width : parent.width
        height: pad.wide ? parent.height : parent.height - grid.height

        Text {
            id: shown

            objectName: "numberLabel"
            x: 16 * pad.u
            y: 10 * pad.u
            width: parent.width - x - erase.width
            height: 42 * pad.u
            verticalAlignment: Text.AlignVCenter
            text: pad.number !== "" ? Phone.format(pad.number) : Telephony.hasModem ? qsTr("Type a number") : qsTr("No SIM or modem")
            color: pad.number !== "" ? Look.ink : Look.muted
            elide: Text.ElideLeft
            font.family: Theme.fontFamily
            font.pixelSize: (pad.number !== "" ? 27 : 17) * pad.u
            font.weight: Font.Light
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: 17 * pad.u
            Accessible.name: pad.number !== "" ? pad.number.split("").join(" ") : text

            MouseArea {
                anchors.fill: parent
                onPressAndHold: pad.menuRequested()
            }
        }
        MouseArea {
            id: erase

            objectName: "erase"
            anchors.right: parent.right
            anchors.verticalCenter: shown.verticalCenter
            width: 44 * pad.u
            height: width
            visible: pad.number !== ""
            onClicked: pad.backspace()
            onPressAndHold: pad.phone.dialedNumber = ""
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("Delete digit")
            Accessible.onPressAction: clicked(null)

            SableIcon {
                anchors.centerIn: parent
                name: "back"
                size: 23 * pad.u
            }
        }

        Column {
            anchors.top: shown.bottom
            anchors.topMargin: 4 * pad.u
            width: parent.width

            Repeater {
                model: pad.found

                MouseArea {
                    id: match

                    required property var modelData

                    objectName: "match"
                    width: side.width
                    height: 44 * pad.u
                    onClicked: pad.phone.call(modelData.number, pad.twoSims ? pad.sim : 0)
                    Accessible.role: Accessible.Button
                    Accessible.name: qsTr("Call %1").arg(modelData.contact.name)
                    Accessible.onPressAction: clicked(null)

                    Rectangle {
                        anchors.fill: parent
                        color: Look.raised
                        visible: match.pressed
                    }
                    Column {
                        x: 16 * pad.u
                        width: parent.width - 2 * x
                        anchors.verticalCenter: parent.verticalCenter

                        Text {
                            width: parent.width
                            text: match.modelData.contact.name
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Look.ink
                            font.family: Theme.fontFamily
                            font.pixelSize: 16 * pad.u
                        }
                        Text {
                            width: parent.width
                            text: Phone.format(match.modelData.number)
                            elide: Text.ElideRight
                            color: Look.muted
                            font.family: Theme.fontFamily
                            font.pixelSize: 13 * pad.u
                        }
                    }
                }
            }
        }

        MouseArea {
            id: simButton

            objectName: "simButton"
            anchors {
                right: parent.right
                rightMargin: 16 * pad.u
                verticalCenter: callButton.verticalCenter
            }
            width: 62 * pad.u
            height: callButton.height
            visible: pad.twoSims
            onClicked: pad.otherSim = Sims.other(Telephony.sims, pad.sim)
            Accessible.role: Accessible.Button
            Accessible.name: pad.sim === 0 ? qsTr("Choose a SIM") : qsTr("Call with %1").arg(Phone.simName(Telephony.sims, pad.sim))
            Accessible.onPressAction: clicked(null)

            Rectangle {
                anchors.fill: parent
                color: simButton.pressed ? Look.raised : Look.black
                border.width: Math.max(1, 1.5 * pad.u)
                border.color: Look.call
            }
            Text {
                anchors.centerIn: parent
                text: pad.sim === 0 ? qsTr("Ask") : Sims.tag(Telephony.sims, pad.sim)
                width: Math.min(implicitWidth, parent.width - 8 * pad.u)
                elide: Text.ElideRight
                color: Sims.color(Telephony.sims, pad.sim, Look.ink)
                font.family: Theme.fontFamily
                font.pixelSize: 15 * pad.u
            }
        }
        MouseArea {
            id: callButton

            objectName: "callButton"
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                margins: 14 * pad.u
                leftMargin: 16 * pad.u
                rightMargin: (simButton.visible ? simButton.width + 24 * pad.u : 16 * pad.u)
            }
            height: 46 * pad.u
            enabled: pad.canCall || (pad.number === "" && pad.last !== "")
            onClicked: pad.call()
            Accessible.role: Accessible.Button
            Accessible.name: label.text
            Accessible.onPressAction: clicked(null)

            Rectangle {
                anchors.fill: parent
                color: Look.call
                opacity: !callButton.enabled ? 0.35 : callButton.pressed ? 0.7 : 1
            }
            Row {
                anchors.centerIn: parent
                spacing: 10 * pad.u

                SableIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "call"
                    size: 24 * pad.u
                    color: Look.black
                }
                Text {
                    id: label

                    anchors.verticalCenter: parent.verticalCenter
                    text: pad.number === "" && pad.last !== "" ? qsTr("Last number") : Phone.isEmergency(pad.number) ? qsTr("Emergency") : qsTr("Call")
                    color: Look.black
                    font.family: Theme.fontFamily
                    font.pixelSize: 17 * pad.u
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    Grid {
        id: grid

        readonly property real cell: pad.wide ? 72 * pad.u : pad.width / 3
        readonly property real row: pad.wide ? pad.height / 4 : 68 * pad.u

        anchors.right: parent.right
        anchors.bottom: parent.bottom
        columns: 3

        Repeater {
            model: [["1", ""], ["2", "ABC"], ["3", "DEF"], ["4", "GHI"], ["5", "JKL"], ["6", "MNO"], ["7", "PQRS"], ["8", "TUV"], ["9", "WXYZ"], ["*", ""], ["0", "+"], ["#", ""]]

            MouseArea {
                id: digit

                required property var modelData

                objectName: "key-" + modelData[0]
                width: grid.cell
                height: grid.row
                onPressed: pad.type(modelData[0])
                onPressAndHold: pad.hold(modelData[0])
                Accessible.role: Accessible.Button
                Accessible.name: modelData[0]
                Accessible.onPressAction: pad.type(modelData[0])

                Rectangle {
                    anchors.fill: parent
                    color: digit.pressed ? Look.accent : Look.black
                    border.width: 1
                    border.color: Look.line
                    // Shared lines, not doubled ones.
                    anchors.rightMargin: -1
                    anchors.bottomMargin: -1
                }
                Column {
                    anchors.centerIn: parent

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: digit.modelData[0]
                        color: digit.pressed ? Look.black : Look.ink
                        font.family: Theme.fontFamily
                        font.pixelSize: 26 * pad.u
                        font.weight: Font.Light
                    }
                    SableIcon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: digit.modelData[0] === "1"
                        name: "voicemail"
                        size: 14 * pad.u
                        color: digit.pressed ? Look.black : Look.muted
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: text !== ""
                        text: digit.modelData[1]
                        color: digit.pressed ? Look.black : Look.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: 11 * pad.u
                    }
                }
            }
        }
    }
}
