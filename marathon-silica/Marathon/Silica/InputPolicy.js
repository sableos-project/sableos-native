.pragma library

// Only classify focus; never inspect the contents of a text field.
function editing(item) {
    for (let p = item; p; p = p.parent) {
        if (p.editableFocused === true)
            return true;
        if (typeof p.cursorPosition === "number" && typeof p.inputMethodHints !== "undefined" && p.readOnly !== true)
            return true;
    }
    return false;
}

function actionsAllowed(focus) {
    return !editing(focus);
}

// Keyboard control activation is explicit: the control itself must be focused,
// no editor may own focus and a held key must not repeatedly invoke an action.
function activationAllowed(event, control, focus) {
    return control.activeFocus && actionsAllowed(focus) && !event.isAutoRepeat;
}

function plain(event) {
    return !(event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier | Qt.GroupSwitchModifier));
}
