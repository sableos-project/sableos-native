pragma ComponentBehavior: Bound

import QtQuick
import Marathon.Silica 1.0 as M

// The keys that do something while a page is in front and no text is being
// typed in it. Window-wide, as the web view has the focus and takes every key.
Item {
    id: keys

    property bool active: false
    // Nothing is loaded: a letter starts an address instead.
    property bool blank: false

    signal pressed(string key)
    signal typed(string letter)

    Instantiator {
        model: ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "Backspace", "Shift+Backspace", "Space", "Shift+Space", "Menu"]

        Shortcut {
            required property string modelData

            sequence: modelData
            autoRepeat: ["I", "O", "Space", "Shift+Space"].indexOf(modelData) !== -1
            enabled: keys.active && M.InputPolicy.actionsAllowed(keys.Window.activeFocusItem) && (keys.blank ? ["Space", "Shift+Space", "Shift+Backspace"].indexOf(modelData) === -1 : ["C", "Q", "Z"].indexOf(modelData) === -1)
            onActivated: {
                if (!keys.active || !M.InputPolicy.actionsAllowed(keys.Window.activeFocusItem))
                    return;
                if (keys.blank && modelData.length === 1)
                    keys.typed(modelData.toLowerCase());
                else
                    keys.pressed(modelData);
            }
        }
    }
}
