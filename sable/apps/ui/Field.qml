import QtQuick
import Sailfish.Silica 1.0
import "Look.js" as Look

// A line to type in, with what it is for above it. Down and Enter move on
// to what follows, Up to what comes before.
FocusScope {
    id: field

    property real u: 1
    property string label
    property string hint
    property alias text: input.text
    property alias input: input
    property bool secret: false
    property bool allowPasswordReveal: false
    readonly property bool passwordToggleVisible: secret && allowPasswordReveal
    property bool passwordRevealed: false

    function hidePassword() {
        passwordRevealed = false;
    }

    function togglePassword() {
        if (!passwordToggleVisible || !enabled || !visible)
            return;
        input.forceActiveFocus();
        const cursor = input.cursorPosition;
        const start = input.selectionStart;
        const end = input.selectionEnd;
        passwordRevealed = !passwordRevealed;
        input.cursorPosition = cursor;
        if (start !== end)
            input.select(start, end);
    }

    onVisibleChanged: if (!visible)
        hidePassword()
    onEnabledChanged: if (!enabled)
        hidePassword()
    onPasswordToggleVisibleChanged: if (!passwordToggleVisible)
        hidePassword()

    Connections {
        target: Qt.application
        function onStateChanged() {
            if (Application.state !== Qt.ApplicationActive)
                field.hidePassword();
        }
    }

    signal entered

    implicitHeight: 58 * u
    Accessible.role: Accessible.EditableText
    Accessible.name: label

    Text {
        x: 16 * field.u
        y: 6 * field.u
        text: field.label
        color: input.activeFocus ? Look.accent : Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 13 * field.u
    }
    TextInput {
        id: input

        objectName: "input"
        x: 16 * field.u
        y: 24 * field.u
        width: field.width - 2 * x - (field.passwordToggleVisible ? reveal.width : 0)
        height: 28 * field.u
        focus: true
        activeFocusOnTab: true
        clip: true
        color: Look.ink
        selectionColor: Look.accent
        echoMode: field.secret && !(field.passwordToggleVisible && field.passwordRevealed) ? TextInput.Password : TextInput.Normal
        // Revealing changes display only. The keyboard is never given a
        // predictive, auto-correcting or sentence-capitalizing password field.
        inputMethodHints: field.passwordToggleVisible ? Qt.ImhSensitiveData | Qt.ImhHiddenText | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase : Qt.ImhNone
        onActiveFocusChanged: if (!activeFocus)
            field.hidePassword()
        Keys.onShortcutOverride: event => {
            if (field.passwordToggleVisible && (event.matches(StandardKey.Copy) || event.matches(StandardKey.Cut)))
                event.accepted = true;
        }
        Keys.onPressed: event => {
            if (field.passwordToggleVisible && (event.matches(StandardKey.Copy) || event.matches(StandardKey.Cut)))
                event.accepted = true;
        }
        font.family: Theme.fontFamily
        font.pixelSize: 18 * field.u
        KeyNavigation.priority: KeyNavigation.AfterItem
        Keys.onReturnPressed: event => {
            event.accepted = true;
            if (!event.isAutoRepeat && event.modifiers === Qt.NoModifier)
                field.entered();
        }
        Keys.onEnterPressed: event => {
            event.accepted = true;
            if (!event.isAutoRepeat && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier))
                field.entered();
        }

        Text {
            visible: input.text === "" && !input.preeditText
            text: field.hint
            color: Look.outline
            font: input.font
        }
    }
    MouseArea {
        anchors.fill: parent
        visible: !input.activeFocus
        onClicked: input.forceActiveFocus()
    }
    MouseArea {
        id: reveal

        objectName: "passwordVisibilityToggle"
        anchors.right: parent.right
        anchors.rightMargin: 6 * field.u
        width: 44 * field.u
        height: parent.height
        visible: field.passwordToggleVisible
        Accessible.role: Accessible.Button
        Accessible.name: field.passwordRevealed ? qsTr("Hide password") : qsTr("Show password")
        Accessible.onPressAction: field.togglePassword()
        onClicked: field.togglePassword()

        Image {
            anchors.centerIn: parent
            width: 24 * field.u
            height: width
            source: reveal.visible ? (field.passwordRevealed ? "image://theme/icon-splus-hide-password" : "image://theme/icon-splus-show-password") : ""
            fillMode: Image.PreserveAspectFit
        }
    }
    Rectangle {
        y: field.height - height
        width: parent.width
        height: input.activeFocus ? Math.max(2, 2 * field.u) : 1
        color: input.activeFocus ? Look.accent : Look.line
    }
}
