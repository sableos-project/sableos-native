// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

// Where open questions are answered: the person's own server (Ollama, LM
// Studio) or a provider under their own key. Everything else stays with
// the model on the phone. Changes are kept as they are made; the button
// tries the server and finds its models.

pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import MarathonOS.Pilot 1.0

Page {
    id: page
    objectName: "serverPage"

    property var server: ({
            provider: "none",
            address: "",
            model: "",
            local_only: true,
            name: ""
        })
    property var models: []
    property bool checking: false
    // The last check's outcome: "" before one, "ok", or pilotd's code.
    property string outcome: ""
    // Controls take their values while the page builds; only later changes
    // are sent.
    property bool ready: false

    readonly property var providers: [
        {
            id: "none",
            name: qsTr("None, only this phone"),
            hosted: false
        },
        {
            id: "ollama",
            name: "Ollama",
            hosted: false
        },
        {
            id: "custom",
            name: qsTr("LM Studio or another server"),
            hosted: false
        },
        {
            id: "openrouter",
            name: "OpenRouter",
            hosted: true
        },
        {
            id: "groq",
            name: "Groq",
            hosted: true
        },
        {
            id: "gemini",
            name: "Google Gemini",
            hosted: true
        }
    ]
    readonly property var provider: providers.find(p => p.id === server.provider) || providers[0]
    readonly property bool chosen: provider.id !== "none"

    function reload() {
        const s = JSON.parse(Pilot.settings());
        if (s.cosgrove)
            server = s.cosgrove;
    }

    // `change`: what is different, a new key included.
    function save(change) {
        if (!ready)
            return;
        const next = {
            provider: server.provider,
            address: server.address,
            model: server.model,
            local_only: server.local_only,
            name: server.name
        };
        for (const k in change)
            next[k] = change[k];
        outcome = "";
        const err = Pilot.setServer(JSON.stringify(next));
        if (err.length)
            Notices.show(err, Notice.Short);
        reload();
    }

    function check() {
        if (checking)
            return;
        // What is still being typed counts too.
        checkButton.forceActiveFocus();
        checking = true;
        outcome = "";
        Pilot.checkServer();
    }

    function outcomeText(code) {
        switch (code) {
        case "":
            return "";
        case "ok":
            return qsTr("It works. Open questions go to %1 now.").arg(server.model);
        case "no_model":
            return qsTr("Found the server. Choose a model below.");
        case "no_address":
            return qsTr("Type the server's address, such as 192.168.1.20.");
        case "plain_http":
            return qsTr("Outside your own network the address has to start with https://.");
        case "local_only":
            return qsTr("This server is outside your own network. Turn off “Local only” to use it.");
        case "no_key":
            return qsTr("This provider needs an API key.");
        case "bad_key":
            return qsTr("The server didn't accept the key.");
        case "not_found":
            return qsTr("The server answered, but not at this address or not for this model.");
        case "limit":
            return qsTr("The provider's limit is reached. Try again later.");
        case "slow":
            return qsTr("The server took too long. A large model can need a minute to load; try again.");
        case "unreachable":
            return qsTr("Couldn't reach the server. Check that it is on, and that it listens on your network and not only on itself.");
        case "offline":
            return qsTr("The phone is offline.");
        default:
            return qsTr("The server sent something that isn't an answer.");
        }
    }

    Component.onCompleted: {
        reload();
        ready = true;
    }

    Connections {
        target: Pilot
        function onServerChecked(json) {
            const r = JSON.parse(json);
            page.checking = false;
            page.models = r.models || [];
            page.outcome = r.ok ? "ok" : r.error;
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
                title: qsTr("Bigger questions")
            }

            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                bottomPadding: Theme.paddingMedium
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.secondaryColor
                text: qsTr("Timers, searches and everything about your own things stay on this phone. Open questions can go to a larger model. Your calendar, messages and contacts are never sent to it.")
            }

            ComboBox {
                id: providerBox
                objectName: "providerBox"
                width: parent.width
                label: qsTr("Answered by")
                currentIndex: Math.max(0, page.providers.findIndex(p => p.id === page.server.provider))
                menu: ContextMenu {
                    Repeater {
                        model: page.providers
                        MenuItem {
                            required property var modelData
                            text: modelData.name
                            onClicked: {
                                page.models = [];
                                page.save({
                                    provider: modelData.id,
                                    model: ""
                                });
                            }
                        }
                    }
                }
            }

            TextField {
                objectName: "addressField"
                width: parent.width
                visible: page.chosen && !page.provider.hosted
                label: qsTr("Address")
                placeholderText: page.server.provider === "ollama" ? "192.168.1.20" : "192.168.1.20:1234/v1"
                inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                text: page.server.address
                EnterKey.onClicked: focus = false
                onActiveFocusChanged: if (!activeFocus && text.trim() !== page.server.address)
                    page.save({
                        address: text
                    })
            }

            PasswordField {
                objectName: "keyField"
                width: parent.width
                visible: page.chosen
                label: page.server.has_key ? qsTr("API key, saved") : page.provider.hosted ? qsTr("API key") : qsTr("API key, if it needs one")
                placeholderText: label
                EnterKey.onClicked: focus = false
                onActiveFocusChanged: if (!activeFocus && text.length > 0) {
                    page.save({
                        key: text
                    });
                    text = "";
                }
            }

            TextSwitch {
                objectName: "localOnlySwitch"
                visible: page.chosen
                text: qsTr("Local only")
                description: qsTr("Only a server on your own network is asked. Off, a company's server may be; names and numbers are replaced before they are sent there.")
                checked: page.server.local_only !== false
                onCheckedChanged: if (page.ready && checked !== (page.server.local_only !== false))
                    page.save({
                        local_only: checked
                    })
            }

            Button {
                id: checkButton
                objectName: "checkButton"
                visible: page.chosen
                anchors.horizontalCenter: parent.horizontalCenter
                enabled: !page.checking
                text: page.checking ? qsTr("Trying it…") : qsTr("Try it")
                onClicked: page.check()
            }

            Label {
                objectName: "outcomeLabel"
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                topPadding: Theme.paddingMedium
                visible: text.length > 0
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: page.outcome === "ok" ? Theme.highlightColor : Theme.primaryColor
                text: page.outcomeText(page.outcome)
            }

            SectionHeader {
                visible: page.chosen && (page.models.length > 0 || page.server.model.length > 0)
                text: qsTr("Model")
            }
            Repeater {
                model: !page.chosen ? [] : page.models.length > 0 ? page.models : page.server.model.length > 0 ? [page.server.model] : []
                delegate: ListItem {
                    id: modelItem
                    required property string modelData
                    readonly property bool current: modelData === page.server.model
                    objectName: "model_" + modelData
                    contentHeight: Theme.itemSizeSmall
                    onClicked: {
                        page.save({
                            model: modelData
                        });
                        page.check();
                    }
                    Label {
                        x: Theme.horizontalPageMargin
                        width: parent.width - 2 * x
                        anchors.verticalCenter: parent.verticalCenter
                        truncationMode: TruncationMode.Fade
                        color: modelItem.current || modelItem.highlighted ? Theme.highlightColor : Theme.primaryColor
                        text: modelItem.current ? "✓ " + modelItem.modelData : modelItem.modelData
                    }
                }
            }

            SectionHeader {
                visible: page.chosen
                text: qsTr("His name")
            }
            TextField {
                objectName: "butlerNameField"
                width: parent.width
                visible: page.chosen
                label: qsTr("What you call him")
                placeholderText: "Cosgrove" // i18n: literal
                maximumLength: 24
                text: page.server.name
                EnterKey.onClicked: focus = false
                onActiveFocusChanged: if (!activeFocus && text.trim() !== page.server.name)
                    page.save({
                        name: text
                    })
            }
        }
        VerticalScrollDecorator {}
    }
}
