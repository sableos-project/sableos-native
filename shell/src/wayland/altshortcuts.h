#pragma once

#include <QtGlobal>

#include <functional>

class QEvent;
class QString;
class QWaylandSeat;

// SableOS: the Q25's Alt held with Space, the BlackBerry key, or Shift and a
// letter, KeyRouting::altShortcut(). Only held: a tapped or locked Alt goes on
// typing the keys' printed symbols.
class AltShortcuts {
  public:
    // A window's key event; true when no window gets it.
    bool                                     filter(QEvent *event, QWaylandSeat *seat);

    std::function<void(const QString &name)> requested;

  private:
    // The key down now, whose release is no window's either.
    quint32 m_scanCode = 0;
};
