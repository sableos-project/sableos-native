pragma ComponentBehavior: Bound
import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Marathon.Platform 1.0
import MarathonOS.Settings 1.0

Page {
    id: page

    function rules() {
        try {
            const parsed = JSON.parse(Settings.keyboardSubstitutions);
            return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : {};
        } catch (_) {
            return {};
        }
    }

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge
        trackpadSelects: true

        Column {
            id: column

            width: parent.width

            PageHeader {
                title: qsTr("Sable Keyboard")
            }
            ComboBox {
                objectName: "languageCombo"
                width: parent.width
                label: qsTr("Language")
                Binding on currentIndex {
                    value: KeyboardSettingsStore.availableLanguages.indexOf(KeyboardSettingsStore.currentLanguage)
                }
                menu: ContextMenu {
                    Repeater {
                        model: KeyboardSettingsStore.availableLanguages

                        MenuItem {
                            required property string modelData

                            text: KeyboardSettingsStore.getLanguageName(modelData)
                            onClicked: KeyboardSettingsStore.currentLanguage = modelData
                        }
                    }
                }
            }

            SectionHeader {
                text: qsTr("Typing")
            }
            TextSwitch {
                objectName: "autoCorrectSwitch"
                text: qsTr("Auto-correct")
                description: qsTr("Corrects misspelled words")
                automaticCheck: false
                checked: KeyboardSettingsStore.autoCorrectEnabled
                onClicked: KeyboardSettingsStore.autoCorrectEnabled = !checked
            }
            TextSwitch {
                objectName: "autoCapitalizeSwitch"
                text: qsTr("Auto-capitalize")
                description: qsTr("Capitalizes the first letter of sentences")
                automaticCheck: false
                checked: KeyboardSettingsStore.autoCapitalizeEnabled
                onClicked: KeyboardSettingsStore.autoCapitalizeEnabled = !checked
            }
            TextSwitch {
                objectName: "predictionsSwitch"
                text: qsTr("Word predictions")
                description: qsTr("Suggests words while you type")
                automaticCheck: false
                checked: KeyboardSettingsStore.predictionsEnabled
                onClicked: KeyboardSettingsStore.predictionsEnabled = !checked
            }
            TextSwitch {
                objectName: "swipeTypingSwitch"
                text: qsTr("Swipe typing")
                description: qsTr("Slide across the letters to type a word")
                automaticCheck: false
                checked: KeyboardSettingsStore.swipeTypingEnabled
                onClicked: KeyboardSettingsStore.swipeTypingEnabled = !checked
            }
            TextSwitch {
                objectName: "hapticSwitch"
                visible: Haptics.available
                text: qsTr("Vibrate on key press")
                description: Settings.vibrationEnabled ? qsTr("A short buzz for each key") : qsTr("Turn on Vibration in Sounds first")
                enabled: Settings.vibrationEnabled
                automaticCheck: false
                checked: KeyboardSettingsStore.hapticFeedbackEnabled
                onClicked: KeyboardSettingsStore.hapticFeedbackEnabled = !checked
            }

            TextSwitch {
                objectName: "doubleSpaceSwitch"
                text: qsTr("Double-space period")
                description: qsTr("On-screen keyboard, in prose only")
                automaticCheck: false
                checked: Settings.keyboardDoubleSpacePeriod
                onClicked: Settings.keyboardDoubleSpacePeriod = !checked
            }
            TextSwitch {
                objectName: "learnWordsSwitch"
                text: qsTr("Learn words")
                automaticCheck: false
                checked: Settings.keyboardLearnWords
                onClicked: Settings.keyboardLearnWords = !checked
            }
            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                text: qsTr("Forget learned words")
                onClicked: Settings.keyboardForgetToken = String(Date.now())
            }
            SectionHeader {
                text: qsTr("Word shortcuts")
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                text: qsTr("A shortcut expands at a space in on-screen prose fields.")
                color: Theme.secondaryColor
            }
            Repeater {
                model: Object.keys(page.rules()).sort()
                delegate: BackgroundItem {
                    required property string modelData
                    contentHeight: Theme.itemSizeSmall
                    onClicked: {
                        const next = page.rules();
                        delete next[modelData];
                        Settings.keyboardSubstitutions = JSON.stringify(next);
                    }
                    Label {
                        x: Theme.horizontalPageMargin
                        width: parent.width - 2 * x
                        anchors.verticalCenter: parent.verticalCenter
                        truncationMode: TruncationMode.Fade
                        text: modelData + " → " + page.rules()[modelData] + "  ·  " + qsTr("Remove")
                    }
                }
            }
            TextField {
                id: trigger
                width: parent.width
                label: qsTr("Shortcut")
                placeholderText: qsTr("Letters or digits")
                inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                maximumLength: 16
            }
            TextField {
                id: expansion
                width: parent.width
                label: qsTr("Expansion")
                inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                maximumLength: 200
            }
            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                text: qsTr("Save shortcut")
                enabled: /^[a-z0-9]{1,16}$/.test(trigger.text.toLowerCase()) && expansion.text.length > 0 && (Object.keys(page.rules()).length < 100 || Object.prototype.hasOwnProperty.call(page.rules(), trigger.text.toLowerCase()))
                onClicked: {
                    const next = page.rules();
                    next[trigger.text.toLowerCase()] = expansion.text;
                    Settings.keyboardSubstitutions = JSON.stringify(next);
                    trigger.text = "";
                    expansion.text = "";
                }
            }
            SectionHeader {
                text: qsTr("Hardware keyboard")
            }
            BackgroundItem {
                objectName: "speedKeysEntry"
                contentHeight: Theme.itemSizeMedium
                Accessible.name: qsTr("Speed keys")
                onClicked: pageStack.push(Qt.resolvedUrl("SpeedKeysPage.qml"))

                Column {
                    x: Theme.horizontalPageMargin
                    width: parent.width - 2 * Theme.horizontalPageMargin
                    anchors.verticalCenter: parent.verticalCenter

                    Label {
                        text: qsTr("Speed keys")
                    }
                    Label {
                        width: parent.width
                        truncationMode: TruncationMode.Fade
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: Theme.secondaryColor
                        text: qsTr("Hold a letter on Home to open an app")
                    }
                }
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                wrapMode: Text.Wrap
                color: Theme.secondaryColor
                text: qsTr("Launcher shortcuts apply only on Home. In apps, keys enter text normally. On Titan 2, Sym opens the symbol picker and swipes only scroll outside text fields.")
            }
        }

        VerticalScrollDecorator {}
    }
}
