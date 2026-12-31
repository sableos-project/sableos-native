#include "backscreen.h"

#include <QCursor>
#include <QGuiApplication>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QQuickItem>
#include <QQuickView>
#include <QQuickWindow>
#include <QSocketNotifier>
#include <QtDebug>
#include <cerrno>
#include <cstdio>
#include <fcntl.h>
#include <unistd.h>

namespace {
    // What the face says goes to the shell, a line each.
    class Touches : public QObject {
        Q_OBJECT

      public slots:
        void tell(const QString &what) {
            std::fputs(qPrintable(what + QLatin1Char('\n')), stdout);
            std::fflush(stdout);
        }
    };
}

int runBackScreen(int argc, char *argv[]) {
    QGuiApplication app(argc, argv);
    QGuiApplication::setOverrideCursor(Qt::BlankCursor);
    QQuickWindow::setTextRenderType(QQuickWindow::QtTextRendering);

    QQuickView view;
    view.setColor(Qt::black);
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.setSource(
        QUrl(QStringLiteral("qrc:/qt/qml/MarathonOS/Shell/qml/components/BackScreenFace.qml")));
    QObject *face = view.rootObject();
    if (!face) {
        qWarning() << "[BackScreen]" << view.errors();
        return 1;
    }
    Touches touches;
    QObject::connect(face, SIGNAL(touched(QString)), &touches, SLOT(tell(QString)));

    fcntl(STDIN_FILENO, F_SETFL, fcntl(STDIN_FILENO, F_GETFL) | O_NONBLOCK);
    QByteArray      waiting;
    QSocketNotifier input(STDIN_FILENO, QSocketNotifier::Read);
    QObject::connect(&input, &QSocketNotifier::activated, &view, [&] {
        char          bytes[4096];
        const ssize_t size = read(STDIN_FILENO, bytes, sizeof bytes);
        if (size < 0 && (errno == EAGAIN || errno == EINTR))
            return;
        if (size <= 0) {
            // Without Qt's own end, which can crash while the screen still draws.
            // The kernel turns the screen off as its device closes.
            _exit(0);
        }
        waiting.append(bytes, size);
        // Only the newest matters.
        const qsizetype end = waiting.lastIndexOf('\n');
        if (end < 0)
            return;
        const QByteArray line = waiting.first(end).split('\n').constLast();
        waiting.remove(0, end + 1);
        face->setProperty("content", QJsonDocument::fromJson(line).object().toVariantMap());
        // Lit with something to see on it.
        if (!view.isVisible())
            view.showFullScreen();
    });
    return QGuiApplication::exec();
}

#include "backscreen.moc"
