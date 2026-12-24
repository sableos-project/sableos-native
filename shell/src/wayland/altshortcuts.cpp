#include "src/wayland/altshortcuts.h"

#include "src/wayland/keyrouting.h"

#include <QKeyEvent>
#include <QWaylandKeyboard>
#include <QWaylandSeat>
#include <QtWaylandCompositor/private/qwaylandkeyboard_p.h>
#include <wayland-server-protocol.h>

bool AltShortcuts::filter(QEvent *event, QWaylandSeat *seat) {
    const QEvent::Type type = event->type();
    if (type != QEvent::KeyPress && type != QEvent::KeyRelease)
        return false;
    const auto   *keyEvent = static_cast<QKeyEvent *>(event);
    const quint32 scanCode = keyEvent->nativeScanCode();
    if (m_scanCode != 0 && scanCode == m_scanCode) {
        if (type == QEvent::KeyRelease && !keyEvent->isAutoRepeat())
            m_scanCode = 0;
        return true;
    }
    if (type != QEvent::KeyPress || keyEvent->isAutoRepeat() || !seat->keyboard())
        return false;
    QWaylandKeyboardPrivate *keyboard = QWaylandKeyboardPrivate::get(seat->keyboard());
    xkb_state               *state    = keyboard->xkbState();
    const auto               held     = [state](const char *name) {
        return xkb_state_mod_name_is_active(state, name, XKB_STATE_MODS_DEPRESSED) > 0;
    };
    if (!state || !held("Mod5"))
        return false;
    const QString name = KeyRouting::altShortcut(scanCode, held(XKB_MOD_NAME_SHIFT));
    if (name.isEmpty())
        return false;
    // The keymap has to see a key go with Alt: let go without one, Alt was a
    // tap, and the next letter would come as its symbol.
    keyboard->updateModifierState(scanCode, WL_KEYBOARD_KEY_STATE_PRESSED);
    keyboard->updateModifierState(scanCode, WL_KEYBOARD_KEY_STATE_RELEASED);
    m_scanCode = scanCode;
    if (requested)
        requested(name);
    return true;
}
