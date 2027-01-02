// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <QDateTime>
#include <QDebug>
#include <QFileInfo>
#include <QElapsedTimer>
#include <QKeyEvent>
#include <QString>

namespace SableInputTrace {
    inline bool enabled() {
        // /etc is already read-only mounted in app sandboxes. The marker is
        // root-controlled, dynamically checked, and expires after ten minutes.
        // A cached check avoids filesystem work on every key or pointer event.
        // Root controls /etc; a sandbox can see the owner as an unmapped UID.
        static thread_local QElapsedTimer timer;
        static thread_local bool          active = false;
        if (!timer.isValid() || timer.elapsed() >= 250) {
            timer.start();
            const QFileInfo marker(QStringLiteral("/etc/sable-input-trace"));
            const qint64    age = marker.lastModified().secsTo(QDateTime::currentDateTime());
            active              = marker.isFile() && !marker.isSymLink() && age >= 0 && age < 600;
        }
        return active;
    }

    inline const char *keyClass(const QKeyEvent &event) {
        switch (event.key()) {
            case Qt::Key_Back: return "back";
            case Qt::Key_Backspace: return "backspace";
            case Qt::Key_Escape: return "escape";
            case Qt::Key_Enter:
            case Qt::Key_Return: return "enter";
            case Qt::Key_Tab:
            case Qt::Key_Backtab: return "tab";
            case Qt::Key_Left:
            case Qt::Key_Right:
            case Qt::Key_Up:
            case Qt::Key_Down: return "arrow";
            case Qt::Key_Alt:
            case Qt::Key_AltGr:
            case Qt::Key_Shift:
            case Qt::Key_Control:
            case Qt::Key_Meta: return "modifier";
            default: return event.text().isEmpty() ? "other" : "printable";
        }
    }

    inline void key(const char *stage, const QKeyEvent &event, bool editing, const char *route) {
        if (enabled())
            qWarning().noquote() << "[SableInputTrace]" << stage << "class=" << keyClass(event)
                                 << "editing=" << editing
                                 << "press=" << (event.type() == QEvent::KeyPress)
                                 << "repeat=" << event.isAutoRepeat() << "route=" << route;
    }

    inline void state(const char *stage, const char *name, bool value) {
        if (enabled())
            qWarning().noquote() << "[SableInputTrace]" << stage << name << value;
    }
}
