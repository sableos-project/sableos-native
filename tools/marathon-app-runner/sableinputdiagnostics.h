// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "../../sable/input/inputtrace.h"
#include <QCoreApplication>
#include <QGuiApplication>
#include <QQuickItem>
#include <QQuickWindow>
#include <QInputMethodQueryEvent>

class SableInputDiagnostics : public QObject {
    Q_OBJECT
  public:
    explicit SableInputDiagnostics(QQuickWindow *window)
        : QObject(window)
        , m_window(window) {
        connect(window, &QQuickWindow::activeFocusItemChanged, this, [this] {
            if (SableInputTrace::enabled())
                SableInputTrace::state("client-focus", "editing=", editing());
        });
        // Shortcut events target the shortcut object, not necessarily the window.
        QCoreApplication::instance()->installEventFilter(this);
    }

    Q_INVOKABLE void action(int action) const {
        // Fixed actions only; callers cannot insert arbitrary strings.
        if (action == 1)
            SableInputTrace::state("mail", "app-password-help-launch=", true);
        else if (action == 2)
            SableInputTrace::state("mail", "oauth-browser-launch=", true);
    }

    bool editing() const {
        QQuickItem *focus = m_window->activeFocusItem();
        if (!focus)
            return false;
        QInputMethodQueryEvent query(Qt::ImEnabled);
        QCoreApplication::sendEvent(focus, &query);
        return query.value(Qt::ImEnabled).toBool();
    }

  protected:
    bool eventFilter(QObject *watched, QEvent *event) override {
        if ((watched == m_window || (event->type() == QEvent::Shortcut && m_window->isActive())) &&
            SableInputTrace::enabled()) {
            switch (event->type()) {
                case QEvent::KeyPress:
                case QEvent::KeyRelease:
                    SableInputTrace::key("client", *static_cast<QKeyEvent *>(event), editing(),
                                         "received");
                    break;
                case QEvent::Shortcut:
                    SableInputTrace::state("client", "shortcut-dispatched=", true);
                    break;
                case QEvent::Wheel:
                    SableInputTrace::state("client", "wheel-editor=", editing());
                    break;
                case QEvent::MouseButtonPress:
                    SableInputTrace::state("client", "pointer-press-editor=", editing());
                    break;
                default: break;
            }
        }
        return false;
    }

  private:
    QQuickWindow *m_window;
};
