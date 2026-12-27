pragma ComponentBehavior: Bound

import MarathonOS.Shell
import QtQuick

// The phone's own menu over whatever is open (Alt and the BlackBerry key):
// the trackpad or a line's letter chooses, Back closes.
FocusScope {
    id: menu

    property bool appOpen: false
    property bool open: false
    readonly property var entries: [
        {
            id: "hub",
            glyph: "tray",
            name: qsTr("Hub")
        },
        {
            id: "assistant",
            glyph: "chat-circle",
            name: qsTr("Ask Cosgrove"),
            assistant: true
        },
        {
            id: "menu",
            glyph: "list",
            name: qsTr("Menu of this app"),
            app: true
        },
        {
            id: "close",
            glyph: "x",
            name: qsTr("Close this app"),
            app: true
        },
        {
            id: "switch",
            glyph: "squares-four",
            name: qsTr("Switch application")
        },
        {
            id: "quicksettings",
            glyph: "sliders-horizontal",
            name: qsTr("Quick settings")
        },
        {
            id: "privacyscreen",
            glyph: "eye-slash",
            name: qsTr("Privacy screen")
        },
        {
            id: "incognito",
            glyph: "detective",
            name: ClipboardManagerCpp.incognito ? qsTr("Stop incognito typing") : qsTr("Incognito typing")
        },
        {
            id: "lock",
            glyph: "lock-simple",
            name: qsTr("Lock")
        }
    ].filter(e => (appOpen || !e.app) && (PilotClient.available || !e.assistant))

    signal chosen(string id)
    signal closed

    function show() {
        open = true;
        list.currentIndex = 0;
        list.forceActiveFocus();
    }

    function close() {
        if (!open)
            return;
        open = false;
        closed();
    }

    function choose(entry) {
        close();
        chosen(entry.id);
    }

    visible: open

    MouseArea {
        anchors.fill: parent
        onClicked: menu.close()

        Rectangle {
            anchors.fill: parent
            color: SableLook.black
            opacity: 0.7
        }
    }

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: Math.min(parent.height, list.contentHeight + SableLook.dp(2))
        color: SableLook.raised

        MouseArea {
            anchors.fill: parent
        }
        Rectangle {
            width: parent.width
            height: SableLook.dp(2)
            color: SableLook.accent
        }
        ListView {
            id: list

            objectName: "systemMenuList"
            anchors.fill: parent
            anchors.topMargin: SableLook.dp(2)
            clip: true
            focus: true
            boundsBehavior: Flickable.StopAtBounds
            highlightMoveDuration: 0
            model: menu.entries
            Keys.onPressed: event => {
                switch (event.key) {
                case Qt.Key_Up:
                    decrementCurrentIndex();
                    break;
                case Qt.Key_Down:
                    incrementCurrentIndex();
                    break;
                case Qt.Key_Return:
                case Qt.Key_Enter:
                case Qt.Key_Select:
                case Qt.Key_Space:
                    menu.choose(menu.entries[currentIndex]);
                    break;
                case Qt.Key_Escape:
                case Qt.Key_Back:
                case Qt.Key_Backspace:
                    menu.close();
                    break;
                default:
                    const typed = event.isAutoRepeat ? "" : event.text.toLowerCase();
                    const picked = typed === "" ? null : menu.entries.find(e => e.name.charAt(0).toLowerCase() === typed);
                    if (picked)
                        menu.choose(picked);
                }
                event.accepted = true;
            }

            delegate: MouseArea {
                id: row

                required property var modelData
                readonly property bool lit: pressed || ListView.isCurrentItem

                objectName: "entry-" + modelData.id
                width: list.width
                // Nine rows must fit the square screens; a tall one has room for a finger.
                height: SableLook.dp(Constants.isSquareScreen ? 38 : 48)
                onClicked: menu.choose(modelData)
                Accessible.role: Accessible.MenuItem
                Accessible.name: modelData.name
                Accessible.onPressAction: clicked(null)

                Rectangle {
                    anchors.fill: parent
                    color: SableLook.accent
                    visible: row.lit
                }
                GlyphIcon {
                    x: SableLook.dp(16)
                    anchors.verticalCenter: parent.verticalCenter
                    name: row.modelData.glyph
                    size: SableLook.dp(22)
                    color: row.lit ? SableLook.black : SableLook.ink
                }
                Text {
                    anchors {
                        left: parent.left
                        leftMargin: SableLook.dp(54)
                        right: parent.right
                        rightMargin: SableLook.dp(16)
                        verticalCenter: parent.verticalCenter
                    }
                    text: row.modelData.name
                    elide: Text.ElideRight
                    color: row.lit ? SableLook.black : SableLook.ink
                    font.family: MTypography.fontFamily
                    font.pixelSize: SableLook.dp(17)
                }
            }
        }
    }
}
