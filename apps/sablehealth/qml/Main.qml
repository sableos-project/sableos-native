// SPDX-License-Identifier: Apache-2.0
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
    onActiveFocusControlChanged: {
        if (content && activeFocusControl)
            Qt.callLater(content.revealFocusedControl, activeFocusControl)
    }

    HealthApp {
        id: content
        anchors.fill: parent
    }
}
