pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Units.js" as Units
import "ui"
import "ui/Look.js" as Look
import "ui/Printed.js" as Printed

// One amount in every unit of its kind at once. Digits type it, Left and
// Right change the kind, Up and Down go through the units and Enter types in
// that one.
FocusScope {
    id: view

    property var page
    readonly property real u: page.u
    readonly property var app: page.app
    readonly property var kind: Units.kind(app.unitStore.value.split("/")[0])
    readonly property var from: kind.units.find(x => x[0] === app.unitStore.value.split("/").slice(1).join("/")) || kind.units[0]
    readonly property var others: kind.units.filter(x => x[0] !== from[0])
    property string typed: "1"
    property bool fresh: true // the next digit starts a new amount
    readonly property real amount: parseFloat(typed) || 0

    function take(value) {
        typed = String(value);
        fresh = true;
    }

    function setUnit(kindId, unit) {
        app.unitStore.value = kindId + "/" + unit;
        list.currentIndex = -1;
        fresh = true;
    }

    function stepKind(by) {
        const n = Units.KINDS.length;
        const next = Units.KINDS[(Units.KINDS.indexOf(kind) + by + n) % n];
        setUnit(next.id, next.units[0][0]);
    }

    // Types in `unit` from now on, starting from what it shows.
    function swap(unit) {
        const value = Units.convert(amount, from, unit);
        setUnit(kind.id, unit[0]);
        take(isFinite(value) ? Number(value.toPrecision(10)) : 0);
    }

    function text(value) {
        return isFinite(value) ? page.calc.fmt(Number(value.toPrecision(value !== 0 && Math.abs(value) < 1 ? 5 : 8))) : "—";
    }

    function pickKind() {
        page.menu.show(qsTr("Convert"), Units.KINDS.map(k => ({
                    icon: k.id === kind.id ? "check" : "",
                    name: k.name,
                    act: () => view.setUnit(k.id, k.units[0][0])
                })));
        page.menu.current = Units.KINDS.indexOf(kind);
    }

    function pickUnit() {
        page.menu.show(kind.name, kind.units.map(x => ({
                    icon: x[0] === from[0] ? "check" : "",
                    name: x[1],
                    key: x[0],
                    act: () => view.setUnit(view.kind.id, x[0])
                })));
        page.menu.current = kind.units.indexOf(from);
    }

    function keyed(event) {
        switch (event.key) {
        case Qt.Key_Left:
            stepKind(-1);
            return true;
        case Qt.Key_Right:
            stepKind(1);
            return true;
        case Qt.Key_Down:
            list.currentIndex = Math.min(list.count - 1, list.currentIndex + 1);
            return true;
        case Qt.Key_Up:
            list.currentIndex = Math.max(-1, list.currentIndex - 1);
            return true;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
            if (list.currentIndex >= 0)
                swap(others[list.currentIndex]);
            else
                pickUnit();
            return true;
        case Qt.Key_Backspace:
            typed = fresh || event.isAutoRepeat || typed.length < 2 ? "0" : typed.slice(0, -1);
            fresh = typed === "0";
            return true;
        case Qt.Key_K:
            pickKind();
            return true;
        }
        const sign = Printed.sign(event.text);
        if (/^[0-9]$/.test(sign)) {
            typed = fresh || typed === "0" ? sign : typed.length < 15 ? typed + sign : typed;
            fresh = false;
            return true;
        }
        if (sign === "." || sign === ",") {
            typed = fresh ? "0." : typed.indexOf(".") >= 0 ? typed : typed + ".";
            fresh = false;
            return true;
        }
        if (sign === "-" || sign === "−") {
            typed = typed.startsWith("-") ? typed.slice(1) : "-" + typed;
            return true;
        }
        return false;
    }

    Rectangle {
        id: amountBox

        width: parent.width
        height: 92 * view.u
        color: Look.heading

        MouseArea {
            x: 16 * view.u
            width: kindName.width + 30 * view.u
            height: 34 * view.u
            onClicked: view.pickKind()
            Accessible.role: Accessible.Button
            Accessible.name: view.kind.name
            Accessible.onPressAction: clicked(null)

            Text {
                id: kindName

                objectName: "kind"
                anchors.verticalCenter: parent.verticalCenter
                text: view.kind.name
                color: Look.accent
                font.family: Theme.fontFamily
                font.pixelSize: 16 * view.u
            }
            SableIcon {
                anchors {
                    left: kindName.right
                    leftMargin: 6 * view.u
                    verticalCenter: parent.verticalCenter
                }
                name: "down"
                size: 16 * view.u
                color: Look.accent
            }
        }
        Text {
            anchors {
                right: parent.right
                rightMargin: 16 * view.u
            }
            y: 7 * view.u
            text: qsTr("‹ › other kinds")
            color: Look.muted
            font.family: Theme.fontFamily
            font.pixelSize: 13 * view.u
        }
        Text {
            objectName: "amount"
            x: 16 * view.u
            y: 32 * view.u
            width: parent.width - unitName.width - 48 * view.u
            height: 56 * view.u
            verticalAlignment: Text.AlignVCenter
            text: (view.typed.startsWith("-") ? "−" : "") + (/e/.test(view.typed) ? view.typed.replace("-", "") : view.page.calc.fmtEntry(view.typed.replace("-", "")))
            fontSizeMode: Text.Fit
            minimumPixelSize: 18 * view.u
            color: Look.ink
            font.family: Theme.fontFamily
            font.pixelSize: 44 * view.u
            font.weight: Font.Light
        }
        MouseArea {
            id: unitName

            anchors.right: parent.right
            y: 32 * view.u
            width: unitText.width + 48 * view.u
            height: 56 * view.u
            onClicked: view.pickUnit()
            Accessible.role: Accessible.Button
            Accessible.name: view.from[1]
            Accessible.onPressAction: clicked(null)

            Text {
                id: unitText

                objectName: "unit"
                anchors {
                    right: chevron.left
                    rightMargin: 6 * view.u
                    verticalCenter: parent.verticalCenter
                }
                text: view.from[1]
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 17 * view.u
            }
            SableIcon {
                id: chevron

                anchors {
                    right: parent.right
                    rightMargin: 16 * view.u
                    verticalCenter: parent.verticalCenter
                }
                name: "down"
                size: 16 * view.u
            }
        }
    }
    SilicaListView {
        id: list

        objectName: "units"
        anchors {
            top: amountBox.bottom
            bottom: parent.bottom
        }
        width: parent.width
        clip: true
        currentIndex: -1
        highlightMoveDuration: 80
        model: view.others

        delegate: MouseArea {
            id: unit

            required property var modelData
            required property int index
            readonly property bool on: ListView.isCurrentItem

            objectName: "unitRow"
            width: list.width
            height: 46 * view.u
            onClicked: view.swap(modelData)
            Accessible.role: Accessible.Button
            Accessible.name: value.text + " " + modelData[1]
            Accessible.onPressAction: clicked(null)

            Rectangle {
                anchors.fill: parent
                color: unit.on || unit.pressed ? Look.raised : Look.black
            }
            Rectangle {
                width: 3 * view.u
                height: parent.height
                color: Look.accent
                visible: unit.on
            }
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: Look.line
            }
            Text {
                x: 16 * view.u
                anchors.verticalCenter: parent.verticalCenter
                text: unit.modelData[1]
                color: Look.muted
                font.family: Theme.fontFamily
                font.pixelSize: 16 * view.u
            }
            Text {
                id: value

                objectName: "value"
                anchors {
                    right: parent.right
                    rightMargin: 16 * view.u
                    verticalCenter: parent.verticalCenter
                }
                text: view.text(Units.convert(view.amount, view.from, unit.modelData)) + " " + unit.modelData[0]
                color: Look.ink
                font.family: Theme.fontFamily
                font.pixelSize: 20 * view.u
                font.weight: Font.Light
            }
        }

        VerticalScrollDecorator {}
    }
}
