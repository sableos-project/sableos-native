// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

// Keys to press together, drawn as keys. For the introduction and the
// lessons, on a phone with a keyboard.

import QtQuick
import Sailfish.Silica 1.0

Row {
    id: demo

    property var keys: []

    spacing: Theme.paddingMedium
    Accessible.role: Accessible.StaticText
    Accessible.name: keys.join(" + ")

    Repeater {
        model: demo.keys

        Row {
            id: one

            required property string modelData
            required property int index

            spacing: demo.spacing

            Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: one.index > 0
                text: "+"
                color: Theme.secondaryColor
            }
            Rectangle {
                width: Math.max(height, cap.implicitWidth + 2 * Theme.paddingLarge)
                height: Theme.itemSizeSmall
                radius: Theme.paddingMedium
                color: Theme.rgba(Theme.highlightBackgroundColor, 0.25)
                border.width: Math.max(1, Theme.paddingSmall / 4)
                border.color: Theme.highlightColor

                Label {
                    id: cap

                    anchors.centerIn: parent
                    text: one.modelData
                    font.family: Theme.fontFamilyHeading
                    color: Theme.primaryColor
                }
            }
        }
    }
}
