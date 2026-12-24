pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// How a book's pages look, shown on its own words as it changes. Left and
// Right change a row, R puts all back as it was at first.
SablePage {
    id: page

    property var app
    property var blocks: []
    readonly property var look: app.look
    readonly property var colors: Reading.themes[look.theme]
    readonly property var fonts: Reading.fonts.concat(app.fonts.map(f => f.name))
    readonly property var sample: blocks.length > 0 ? blocks.slice(0, 6) : [
        {
            kind: "heading",
            text: qsTr("Chapter 1")
        },
        {
            kind: "text",
            text: qsTr("This is how the pages of your books look. Change what is below, and it changes here.")
        },
        {
            kind: "text",
            text: qsTr("Every book is shown so until you choose otherwise.")
        }
    ]
    readonly property var rows: {
        const signed = n => n > 0 ? "+" + n : String(n);
        const along = (key, name, told) => ({
                    name: name,
                    value: told(look[key]),
                    by: by => app.setLook(key, Reading.along(key, look[key], by))
                });
        const among = (key, all, name, told) => ({
                    name: name,
                    value: told,
                    by: by => app.setLook(key, all[(Math.max(0, all.indexOf(look[key])) + by + all.length) % all.length])
                });
        const turned = (key, name) => ({
                    name: name,
                    on: look[key],
                    by: () => app.setLook(key, !look[key])
                });
        return [among("theme", Reading.themeOrder, qsTr("Paper"), colors.name),
            {
                name: qsTr("Text size"),
                value: String(Reading.sizes.indexOf(look.size) + 1),
                by: by => app.setLook("size", Reading.step(Reading.sizes, look.size, by))
            },
            among("font", fonts, qsTr("Letters"), look.font === "serif" ? qsTr("With serifs") : look.font === "sans" ? qsTr("Plain") : look.font), along("spacing", qsTr("Line height"), n => n.toFixed(2)), among("align", Reading.aligns, qsTr("Edges"), Reading.alignNames[Reading.aligns.indexOf(look.align)]), along("margin", qsTr("Side margins"), String), along("gap", qsTr("Between paragraphs"), String), along("indent", qsTr("First line set in"), String), along("letters", qsTr("Between letters"), signed), along("words", qsTr("Between words"), signed), turned("hyphens", qsTr("Part long words")), turned("own", qsTr("The book's own styles")),
            {
                name: qsTr("All as it was at first"),
                value: "",
                by: null,
                act: () => app.kept.value = "{}"
            }
        ];
    }

    function focusRow(index) {
        list.currentIndex = Math.max(0, Math.min(list.count - 1, index));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        list.forceLayout();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    objectName: "looksPage"
    Component.onCompleted: app.loadFonts()
    onStatusChanged: if (status === PageStatus.Active)
        focusRow(Math.max(0, list.currentIndex))
    keyed: event => {
        switch (event.key) {
        case Qt.Key_Down:
        case Qt.Key_Up:
            focusRow(list.currentIndex + (event.key === Qt.Key_Down ? 1 : -1));
            return true;
        case Qt.Key_R:
            app.kept.value = "{}";
            return true;
        }
        return false;
    }

    Rectangle {
        id: preview

        width: parent.width
        height: Math.round(parent.height * 0.4)
        color: page.colors.paper
        clip: true

        Column {
            objectName: "preview"
            y: 10 * page.u
            width: parent.width

            Repeater {
                model: page.sample

                BlockView {
                    required property var modelData

                    width: preview.width
                    u: page.u
                    block: modelData
                    look: page.look
                    colors: page.colors
                    ownFont: page.app.ownFont
                }
            }
        }
    }
    ListView {
        id: list

        objectName: "looks"
        anchors {
            top: preview.bottom
            bottom: hint.top
        }
        width: parent.width
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: false
        highlightMoveDuration: 0
        // How many there are does not change, only what they say.
        model: page.rows.length
        delegate: Item {
            id: line

            required property int index
            readonly property var row: page.rows[index]
            readonly property bool turned: row.on !== undefined

            objectName: "lookRow"
            width: list.width
            height: 42 * page.u
            onActiveFocusChanged: if (activeFocus)
                (turned ? toggle : stepper).forceActiveFocus()

            StepRow {
                id: stepper

                width: parent.width
                contentHeight: 42 * page.u
                u: page.u
                visible: !line.turned
                title: line.row.name
                value: line.row.value || ""
                trailing: line.row.by ? "\u2039  " + value + "  \u203A" : ""
                onStepped: by => {
                    if (line.row.by)
                        line.row.by(by);
                }
                onClicked: line.row.act ? line.row.act() : line.row.by(1)
            }
            // A finger's: less at the left of the value.
            MouseArea {
                anchors.right: parent.right
                width: 110 * page.u
                height: parent.height
                visible: !line.turned && !!line.row.by
                onClicked: mouse => {
                    page.focusRow(line.index);
                    line.row.by(mouse.x < width / 2 ? -1 : 1);
                }
            }
            ToggleRow {
                id: toggle

                width: parent.width
                contentHeight: 42 * page.u
                u: page.u
                visible: line.turned
                title: line.row.name
                on: line.row.on === true
                onToggled: line.row.by(1)
                Keys.onLeftPressed: line.row.by(1)
                Keys.onRightPressed: line.row.by(1)
            }
        }
    }
    Text {
        id: hint

        anchors.bottom: parent.bottom
        width: parent.width
        height: 24 * page.u
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: qsTr("Fonts in Documents/Fonts are listed under Letters")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }
}
