// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

// Hold Space in an empty question field to talk; let go, and what was said
// is asked. A tap does nothing, as a blank there never did. Only a real key
// counts: the on-screen keyboard says nothing about being let go.

import QtQuick

Item {
    id: hold

    // The field's own editor, whose keys come here first, and its text.
    required property Item editor
    required property string text

    property bool _down: false

    Component.onCompleted: editor.Keys.forwardTo = [hold]

    Keys.onPressed: event => {
        if (event.key !== Qt.Key_Space || event.modifiers !== Qt.NoModifier)
            return;
        if (!_down && (text !== "" || !Conversation.voiceAvailable))
            return;
        event.accepted = true;
        if (event.isAutoRepeat)
            return;
        _down = true;
        wait.restart();
    }
    Keys.onReleased: event => {
        if (event.key !== Qt.Key_Space || !_down)
            return;
        event.accepted = true;
        if (!event.isAutoRepeat)
            end();
    }

    function end() {
        wait.stop();
        _down = false;
        Conversation.release();
    }

    // The release goes to whoever has the keys by then.
    Connections {
        target: hold.editor
        function onActiveFocusChanged() {
            if (hold._down && !hold.editor.activeFocus)
                hold.end();
        }
    }

    Timer {
        id: wait
        interval: 300
        onTriggered: Conversation.listen(true)
    }
}
