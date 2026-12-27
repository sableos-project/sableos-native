pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick
import Sailfish.Silica 1.0 as Silica

// A permission prompt as a sheet on the lower part of the screen: the question,
// why, and the answers in a row. Lies in Marathon's PermissionDialog, which
// knows what is asked and answers it.
FocusScope {
    id: root

    objectName: "sablePermission"

    // The PermissionDialog around this.
    required property var dialog
    // Android offers "only this time"; a refusal of one of the phone's own
    // apps is kept.
    readonly property bool onceOffered: dialog.asking && !!dialog.options.once
    readonly property var answers: {
        if (!dialog.asking)
            return [
                {
                    "name": "allowButton",
                    "label": qsTr("OK"),
                    "granted": false,
                    "once": false
                }
            ];
        const list = [
            {
                "name": "denyButton",
                "label": dialog.options.once !== undefined || dialog.kind !== "" ? qsTr("Deny") : qsTr("Never"),
                "granted": false,
                "once": false
            }
        ];
        if (onceOffered)
            list.push({
                "name": "onceButton",
                "label": qsTr("Just once"),
                "granted": true,
                "once": true
            });
        list.push({
            "name": "allowButton",
            "label": qsTr("Allow"),
            "granted": true,
            "once": false
        });
        return list;
    }
    // The answer the keys are on: at first the safe one.
    property int at: 0
    // Shown once a key is used.
    property bool keyed: false

    function question() {
        if (!dialog.asking)
            return dialog.appName;
        const what = dialog.phrase(dialog.allPermissions);
        if (dialog.kind === "background")
            return qsTr("Let %1 use your %2 all the time?").arg(dialog.appName).arg(what);
        if (dialog.kind === "precise")
            return qsTr("Let %1 use your precise location?").arg(dialog.appName);
        if (dialog.options.accuracy === "approximate")
            return qsTr("Let %1 use your approximate location?").arg(dialog.appName);
        return qsTr("Let %1 use your %2?").arg(dialog.appName).arg(what);
    }

    function why() {
        const parts = [];
        if (dialog.asking && dialog.allPermissions.length === 1)
            parts.push(dialog.permissionSubtitle(dialog.allPermissions[0]));
        if (dialog.refusedPermissions.length > 0)
            parts.push(qsTr("Only the phone's own apps can have %1.").arg(dialog.phrase(dialog.refusedPermissions)));
        return parts.filter(p => p !== "").join(" ");
    }

    function choose(answer) {
        dialog.answer(answer.granted, answer.once, preciseSwitch.visible && preciseSwitch.checked, limitedSwitch.visible && limitedSwitch.checked);
    }

    function reset() {
        at = 0;
        keyed = false;
        preciseSwitch.checked = !!dialog.options.preciseDefault;
        limitedSwitch.checked = false;
        if (dialog.visible)
            forceActiveFocus();
    }

    anchors.fill: parent
    Component.onCompleted: reset()

    Connections {
        function onOptionsChanged() {
            root.reset();
        }
        function onVisibleChanged() {
            root.reset();
        }

        target: root.dialog
    }

    Keys.onLeftPressed: {
        keyed = true;
        at = Math.max(0, at - 1);
    }
    Keys.onRightPressed: {
        keyed = true;
        at = Math.min(answers.length - 1, at + 1);
    }
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Select) {
            if (!event.isAutoRepeat)
                choose(answers[Math.min(at, answers.length - 1)]);
            event.accepted = true;
        }
    }

    Rectangle {
        anchors.fill: parent
        color: SableLook.black
        opacity: 0.6
    }

    Rectangle {
        id: sheet

        objectName: "permissionSheet"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Constants.navBarHeight
        height: Math.min(asked.implicitHeight + buttons.height, parent.height - Constants.statusBarHeight - anchors.bottomMargin)
        color: SableLook.raised

        Rectangle {
            width: parent.width
            height: SableLook.hairline
            color: SableLook.outline
        }

        Flickable {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: buttons.top
            clip: true
            contentHeight: asked.implicitHeight
            interactive: contentHeight > height

            Column {
                id: asked

                width: parent.width
                topPadding: SableLook.dp(20)
                bottomPadding: SableLook.dp(16)
                spacing: SableLook.dp(6)

                Text {
                    objectName: "permissionQuestion"
                    x: SableLook.dp(20)
                    width: parent.width - 2 * x
                    text: root.question()
                    wrapMode: Text.Wrap
                    color: SableLook.ink
                    font.family: Silica.Theme.fontFamilyHeading
                    font.pixelSize: SableLook.dp(22)
                    font.weight: Font.Light
                }
                Text {
                    objectName: "permissionWhy"
                    x: SableLook.dp(20)
                    width: parent.width - 2 * x
                    visible: text !== ""
                    text: root.why()
                    wrapMode: Text.Wrap
                    color: SableLook.muted
                    font.family: Silica.Theme.fontFamily
                    font.pixelSize: SableLook.dp(15)
                }
                Silica.TextSwitch {
                    id: preciseSwitch

                    objectName: "preciseSwitch"
                    visible: root.dialog.options.accuracy === "choice"
                    text: qsTr("Precise location")
                }
                Silica.TextSwitch {
                    id: limitedSwitch

                    objectName: "limitedSwitch"
                    visible: !!root.dialog.options.limited
                    text: qsTr("Only photos I pick")
                }
            }
        }

        Row {
            id: buttons

            anchors.bottom: parent.bottom
            width: parent.width
            height: SableLook.dp(56)

            Repeater {
                model: root.answers

                delegate: MouseArea {
                    id: button

                    required property var modelData
                    required property int index
                    readonly property bool primary: modelData.granted && !modelData.once

                    objectName: modelData.name
                    width: buttons.width / root.answers.length
                    height: buttons.height
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.label
                    Accessible.onPressAction: root.choose(modelData)
                    onClicked: root.choose(modelData)

                    Rectangle {
                        anchors.fill: parent
                        color: button.primary ? SableLook.accent : button.pressed ? SableLook.line : "transparent"
                        border.width: root.keyed && root.at === button.index ? 2 * SableLook.hairline : SableLook.hairline
                        border.color: root.keyed && root.at === button.index ? SableLook.ink : SableLook.line
                    }
                    Text {
                        anchors.centerIn: parent
                        text: button.modelData.label
                        color: button.primary ? SableLook.black : SableLook.ink
                        font.family: Silica.Theme.fontFamily
                        font.pixelSize: SableLook.dp(16)
                        font.weight: button.primary ? Font.DemiBold : Font.Normal
                    }
                }
            }
        }
    }
}
