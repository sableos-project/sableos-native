.pragma library
.import "InputPolicy.js" as InputPolicy

function isMenuKey(event) {
    return event.key === Qt.Key_Menu || (event.key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))
        || (event.key === Qt.Key_M && (event.modifiers & Qt.ControlModifier));
}

// Ctrl+M / Menu opens the push-up menu at the end of the content, otherwise the pull-down menu.
function openPulley(view, event, focus) {
    if (!InputPolicy.actionsAllowed(focus) || !isMenuKey(event) || event.isAutoRepeat)
        return false;
    const menu = view.pushUpMenu && view.atYEnd && !view.atYBeginning ? view.pushUpMenu
               : view.pullDownMenu ? view.pullDownMenu : view.pushUpMenu;
    if (!menu || !menu.openFromKeyboard || !menu.enabled || !menu.visible)
        return false;
    menu.openFromKeyboard(view);
    event.accepted = true;
    return true;
}

function scrollTo(view, y) {
    const top = view.originY;
    const bottom = view.originY + Math.max(0, view.contentHeight - view.height);
    view.contentY = Math.max(top, Math.min(bottom, y));
}

function isScrollKey(event) {
    return [Qt.Key_Up, Qt.Key_Down, Qt.Key_PageUp, Qt.Key_PageDown, Qt.Key_Home, Qt.Key_End].indexOf(event.key) !== -1 && InputPolicy.plain(event);
}

// Scroll the viewport without changing its current index or focus.
function scrollKey(view, event, line) {
    if (!InputPolicy.plain(event))
        return false;
    switch (event.key) {
    case Qt.Key_Up: scrollTo(view, view.contentY - line); break;
    case Qt.Key_Down: scrollTo(view, view.contentY + line); break;
    case Qt.Key_PageUp: scrollTo(view, view.contentY - view.height * 0.9); break;
    case Qt.Key_PageDown: scrollTo(view, view.contentY + view.height * 0.9); break;
    case Qt.Key_Home: scrollTo(view, view.originY); break;
    case Qt.Key_End: scrollTo(view, view.originY + view.contentHeight); break;
    default: return false;
    }
    event.accepted = true;
    return true;
}
