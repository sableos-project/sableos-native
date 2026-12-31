// SPDX-License-Identifier: Apache-2.0
import QtQuick
import QtQuick.Controls
import Sable.Health

ApplicationWindow {
    id: window
    visible: true
    width: 432
    height: 560
    title: qsTr("Sable Health") + " · " + content.pageTitle
    color: content.backgroundColor
    palette.window: content.surfaceColor
    palette.windowText: content.inkColor
    palette.base: content.surfaceColor
    palette.text: content.inkColor
    palette.button: content.surfaceColor
    palette.buttonText: content.inkColor
    palette.highlight: content.accentColor
    palette.highlightedText: content.dark ? "#000000" : "#FFFFFF"
    palette.mid: content.secondaryColor
    palette.dark: content.secondaryColor
    palette.placeholderText: content.secondaryColor
    onActiveFocusControlChanged: focusReveal.restart()

    // Defer scrolling until the focus and layout changes have settled.
    Timer {
        id: focusReveal
        interval: 0
        repeat: false
        onTriggered: {
            if (window.activeFocusControl)
                content.revealFocusedControl(window.activeFocusControl);
        }
    }

    HealthApp {
        id: content
        anchors.fill: parent
    }
}
