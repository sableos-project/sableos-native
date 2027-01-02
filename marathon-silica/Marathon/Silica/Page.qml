import QtQuick
import "InputPolicy.js" as InputPolicy
import Sailfish.Silica as S
import "ViewKeys.js" as ViewKeys
import "TrackpadLists.js" as TrackpadLists

S.Page {
    id: root

    function _stack() {
        for (let p = root.parent; p; p = p.parent) {
            if (p.hasOwnProperty("navigateBack") && p.hasOwnProperty("depth"))
                return p;
        }
        return null;
    }

    property Item _lastFocus

    function _contains(item) {
        for (let p = item; p; p = p.parent) {
            if (p === root)
                return true;
        }
        return false;
    }

    // Coming back to a page puts focus where it was.
    onStatusChanged: {
        if (status !== S.PageStatus.Active)
            return;
        if (_lastFocus && _contains(_lastFocus) && _lastFocus.visible)
            _lastFocus.forceActiveFocus();
        else if (!root.activeFocus)
            root.forceActiveFocus();
    }

    Connections {
        target: root.Window.window
        function onActiveFocusItemChanged() {
            if (!root)
                return;
            const item = root.Window.activeFocusItem;
            if (item && item !== root && root._contains(item))
                root._lastFocus = item;
        }
    }
    // With the page itself focused, the menu keys open its view's pulley menu.
    function _pulleyView(item) {
        // A BackgroundItem's children are its content's data: Timers too.
        if (!item.children)
            return null;
        for (let i = 0; i < item.children.length; ++i) {
            const child = item.children[i];
            if (child.hasOwnProperty("pullDownMenu") && (child.pullDownMenu || child.pushUpMenu))
                return child;
            const inner = root._pulleyView(child);
            if (inner)
                return inner;
        }
        return null;
    }

    function _scrollView(item) {
        if (!item || !item.visible || !item.enabled || !item.children)
            return null;
        if (typeof item.contentY === "number" && typeof item.contentHeight === "number" && item.contentHeight > item.height)
            return item;
        for (const child of item.children) {
            const view = _scrollView(child);
            if (view)
                return view;
        }
        return null;
    }
    // qmllint disable unqualified
    readonly property bool _scrollOnly: typeof SableScrollOnly !== "undefined" && SableScrollOnly
    // qmllint enable unqualified
    Keys.onPressed: function (event) {
        if (!InputPolicy.actionsAllowed(root.Window.activeFocusItem))
            return;
        if (root._scrollOnly && ViewKeys.isScrollKey(event)) {
            const scroll = root._scrollView(root);
            if (scroll && ViewKeys.scrollKey(scroll, event, S.Theme.itemSizeSmall))
                return;
        }
        const view = root._pulleyView(root);
        if (view && ViewKeys.openPulley(view, event, root.Window.activeFocusItem))
            return;
        // With nothing selected, the trackpad's first step shows the
        // selection in this page's list, where it is, without moving it.
        const list = TrackpadLists.current();
        if (list && TrackpadLists.pageOf(list) === root && TrackpadLists.isStepKey(list, event.key)) {
            list._trackpadReveal();
            event.accepted = true;
        }
    }

    // The compositor passes Escape to Keel apps; one that no menu or dialog
    // used is the system back.
    Keys.onEscapePressed: function (event) {
        if (!InputPolicy.actionsAllowed(root.Window.activeFocusItem)) {
            event.accepted = false;
            return;
        }
        const stack = root._stack();
        if (stack && stack.depth > 1) {
            if (root.backNavigation)
                stack.navigateBack();
        } else if (typeof __silica_applicationwindow_instance !== "undefined" && __silica_applicationwindow_instance && __silica_applicationwindow_instance.handleBack) {
            __silica_applicationwindow_instance.handleBack();
        }
        event.accepted = true;
    }
}
