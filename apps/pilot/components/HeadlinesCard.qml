// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

// The news: a row for each headline, with whose it is and when. A row
// opens the story in the browser.

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Pilot 1.0

Glass {
    id: card

    property var items: []

    objectName: "headlinesCard"

    Repeater {
        model: card.items
        delegate: BackgroundItem {
            id: row
            required property var modelData
            required property int index

            objectName: "headline" + index
            width: parent ? parent.width : 0
            height: story.height + 2 * Theme.paddingMedium
            Accessible.name: title.text
            onClicked: Pilot.openUrl(modelData.url)

            Column {
                id: story
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                Label {
                    id: title
                    width: parent.width
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    font.pixelSize: Theme.fontSizeSmall
                    color: row.highlighted ? Theme.highlightColor : Theme.primaryColor
                    text: row.modelData.title
                }
                Label {
                    width: parent.width
                    truncationMode: TruncationMode.Fade
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: row.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                    text: row.modelData.at > 0 ? row.modelData.source + " · " + Format.formatDate(new Date(row.modelData.at * 1000), Formatter.DurationElapsed) : row.modelData.source // i18n: literal
                }
            }
        }
    }
}
