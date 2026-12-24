pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import "Reading.js" as Reading
import "sable/ui"
import "sable/ui/Look.js" as Look

// The dictionary. The first letters of a word find it: among those on the
// page being read, then among all.
SablePage {
    id: page

    property var app
    property string word // looked up at once, when it is given
    property var near: [] // the words on the page being read
    property string suggested // what `words` are suggestions for
    property var words: []
    property var entry: null // what was looked up: { word, senses }
    property string asked
    property string problem
    readonly property var rows: {
        if (entry)
            return entry.senses;
        const typed = field.text.trim().toLowerCase();
        const here = near.filter(w => w.toLowerCase().startsWith(typed)).slice(0, 40);
        const rest = typed === "" ? [] : words.filter(w => !here.some(h => h.toLowerCase() === w));
        return here.map(w => ({
                    word: w,
                    here: true
                })).concat(rest.map(w => ({
                    word: w,
                    here: false
                })));
    }

    objectName: "lookupPage"
    steps: true
    Component.onCompleted: if (word !== "")
        look(word)
    onStatusChanged: if (status === PageStatus.Active && !entry && word === "")
        field.forceActiveFocus()

    function suggest() {
        const typed = field.text.trim();
        if (typed === "")
            return;
        app.service.ask("Words", "s", [typed], json => {
            if (field.text.trim() === typed)
                page.words = JSON.parse(json);
        }, (name, words) => page.problem = String(words || name));
    }

    function look(word) {
        if (word.trim() === "")
            return;
        app.service.ask("Define", "s", [word], json => {
            page.asked = word.trim();
            page.problem = "";
            page.entry = JSON.parse(json);
            page.forceActiveFocus();
            list.positionViewAtBeginning();
        }, (name, words) => page.problem = String(words || name));
    }

    function another(text) {
        entry = null;
        words = [];
        field.text = text;
        field.forceActiveFocus();
        suggest();
    }

    function select(index) {
        list.currentIndex = Math.max(0, Math.min(list.count - 1, index));
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
        list.forceLayout();
        if (list.currentItem)
            list.currentItem.forceActiveFocus();
    }

    function scroll(by) {
        const lowest = Math.max(list.originY, list.originY + list.contentHeight - list.height);
        list.contentY = Math.max(list.originY, Math.min(lowest, list.contentY + by * 80 * u));
    }

    keyed: event => {
        const down = event.key === Qt.Key_Down || event.key === Qt.Key_Space;
        if (entry && (down || event.key === Qt.Key_Up)) {
            scroll(down ? 1 : -1);
            return true;
        }
        if (!entry && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
            if (event.key === Qt.Key_Up && list.currentIndex <= 0)
                field.forceActiveFocus();
            else
                select(list.currentIndex + (event.key === Qt.Key_Down ? 1 : -1));
            return true;
        }
        if (event.key === Qt.Key_Backspace) {
            another(entry ? "" : field.text.slice(0, -1));
            return true;
        }
        if (!(event.modifiers & Qt.ControlModifier) && /^[^\s\x00-\x1f\x7f]$/.test(event.text)) {
            another(entry ? event.text : field.text + event.text);
            return true;
        }
        return false;
    }

    TitleBar {
        id: title

        width: parent.width
        u: page.u
        title: page.entry ? page.entry.word || page.asked : qsTr("Dictionary")
        note: page.entry && page.entry.word !== "" && page.entry.word !== page.asked.toLowerCase() ? page.asked : ""
        icon: page.entry ? "search" : ""
        iconName: qsTr("Another word")
        onIconClicked: page.another("")
    }
    Field {
        id: field

        objectName: "word"
        anchors.top: title.bottom
        width: parent.width
        height: visible ? implicitHeight : 0
        visible: !page.entry
        u: page.u
        label: qsTr("Word")
        hint: page.near.length > 0 ? qsTr("Its first letters, or Down for one on the page") : ""
        input.inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
        onTextChanged: {
            list.currentIndex = -1;
            page.suggest();
        }
        // The word as typed, or the first it is the beginning of.
        onEntered: {
            const typed = text.trim().toLowerCase();
            const all = page.rows.map(r => r.word);
            page.look(all.some(w => w.toLowerCase() === typed) || all.length === 0 ? text : all[0]);
        }
        Keys.onDownPressed: page.select(0)
    }
    ListView {
        id: list

        objectName: "rows"
        anchors {
            top: field.bottom
            bottom: source.top
        }
        width: parent.width
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: false
        highlightMoveDuration: 0
        currentIndex: -1
        model: page.rows
        delegate: page.entry ? meaning : suggestion

        Component {
            id: suggestion

            ListRow {
                required property var modelData

                objectName: "wordRow"
                width: ListView.view.width
                contentHeight: 40 * page.u
                u: page.u
                title: modelData.word || ""
                trailing: modelData.here ? qsTr("on this page") : ""
                onClicked: page.look(modelData.word)
            }
        }
        Component {
            id: meaning

            Item {
                id: sense

                required property var modelData
                required property int index

                objectName: "sense"
                width: ListView.view.width
                height: words.height + 20 * page.u

                Text {
                    x: 16 * page.u
                    y: 10 * page.u
                    text: sense.index + 1
                    color: Look.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: 17 * page.u
                }
                Column {
                    id: words

                    x: 44 * page.u
                    y: 10 * page.u
                    width: parent.width - x - 16 * page.u
                    spacing: 3 * page.u

                    Line {
                        objectName: "meaning"
                        text: "<i>" + (sense.modelData.kind || "") + "</i> &nbsp;" + Reading.plain(sense.modelData.meaning || "").replace(/\n/g, "<br>") // i18n: literal
                        size: 17
                        color: Look.ink
                    }
                    Repeater {
                        model: sense.modelData.examples || []

                        Line {
                            required property string modelData

                            text: "“" + Reading.plain(modelData) + "”"
                        }
                    }
                    Line {
                        objectName: "from"
                        visible: text !== ""
                        text: Reading.plain(sense.modelData.from || "")
                        size: 13
                    }
                    Line {
                        readonly property var same: sense.modelData.same || []

                        visible: same.length > 0
                        text: qsTr("Also: %1").arg(Reading.plain(same.join(", ")))
                    }
                }
                Rectangle {
                    y: parent.height - 1
                    width: parent.width
                    height: 1
                    color: Look.line
                }
            }
        }
    }
    EmptyNote {
        u: page.u
        visible: page.problem !== "" || (page.entry !== null && page.entry.senses.length === 0)
        title: page.problem !== "" ? page.problem : qsTr("“%1” is not in the dictionary").arg(page.asked)
        text: page.problem !== "" ? "" : qsTr("Type another word.")
    }
    Text {
        id: source

        anchors.bottom: parent.bottom
        width: parent.width
        height: 24 * page.u
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: page.entry ? qsTr("Type for another word · WordNet 3.1, Princeton University") : qsTr("Your own dictionaries go in Documents/Dictionaries")
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: 12 * page.u
    }

    component Line: Text {
        property real size: 15

        width: parent ? parent.width : 0
        textFormat: Text.StyledText
        wrapMode: Text.Wrap
        color: Look.muted
        font.family: Theme.fontFamily
        font.pixelSize: size * page.u
    }
}
