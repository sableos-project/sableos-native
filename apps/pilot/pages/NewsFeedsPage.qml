// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

// The RSS and Atom feeds the headlines are read from. A feed is read once
// before it is added, so what is not one is said at once.

pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Pilot 1.0

Page {
    id: page
    objectName: "newsFeedsPage"

    property var feeds: []
    property bool adding: false
    property string outcome: ""

    function reload() {
        feeds = JSON.parse(Pilot.newsFeeds());
    }

    function add() {
        if (adding || address.text.trim().length === 0)
            return;
        adding = true;
        outcome = "";
        Pilot.addNewsFeed(address.text.trim());
    }

    Component.onCompleted: reload()

    Connections {
        target: Pilot
        function onNewsFeedAdded(name) {
            page.adding = false;
            page.outcome = name.length > 0 ? qsTr("Added %1.").arg(name) : qsTr("There is no news feed at that address, or it is in the list already.");
            if (name.length > 0)
                address.text = "";
            page.reload();
        }
    }

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge * 2
        trackpadSelects: true

        Column {
            id: column
            width: parent.width

            PageHeader {
                title: qsTr("News")
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                bottomPadding: Theme.paddingMedium
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: qsTr("Ask “What's in the news?” for the latest from these. Hold one to remove it.")
            }
            Repeater {
                model: page.feeds
                delegate: ListItem {
                    id: feed
                    required property var modelData
                    required property int index

                    objectName: "feed" + index
                    contentHeight: Theme.itemSizeMedium
                    Accessible.name: modelData.name
                    onClicked: openMenu()
                    menu: ContextMenu {
                        MenuItem {
                            text: qsTr("Remove")
                            onClicked: {
                                const err = Pilot.removeNewsFeed(feed.modelData.url);
                                if (err.length > 0)
                                    Notices.show(err, Notice.Short);
                                page.reload();
                            }
                        }
                    }
                    Column {
                        x: Theme.horizontalPageMargin
                        width: parent.width - 2 * x
                        anchors.verticalCenter: parent.verticalCenter
                        Label {
                            width: parent.width
                            truncationMode: TruncationMode.Fade
                            color: feed.highlighted ? Theme.highlightColor : Theme.primaryColor
                            text: feed.modelData.name
                        }
                        Label {
                            width: parent.width
                            truncationMode: TruncationMode.Fade
                            font.pixelSize: Theme.fontSizeExtraSmall
                            color: feed.highlighted ? Theme.secondaryHighlightColor : Theme.secondaryColor
                            text: feed.modelData.url
                        }
                    }
                }
            }
            SectionHeader {
                text: qsTr("Add a feed")
            }
            TextField {
                id: address
                objectName: "feedAddress"
                width: parent.width
                label: qsTr("Address")
                placeholderText: "https://example.com/rss.xml" // i18n: literal
                inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                EnterKey.onClicked: page.add()
            }
            Button {
                objectName: "addFeedButton"
                anchors.horizontalCenter: parent.horizontalCenter
                enabled: !page.adding
                text: page.adding ? qsTr("Reading it…") : qsTr("Add")
                onClicked: page.add()
            }
            Label {
                objectName: "feedOutcome"
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                topPadding: Theme.paddingMedium
                visible: text.length > 0
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.primaryColor
                text: page.outcome
            }
        }
        VerticalScrollDecorator {}
    }
}
