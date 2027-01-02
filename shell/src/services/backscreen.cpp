#include "backscreen.h"
#include "reartappolicy.h"

#include <QCursor>
#include <QGuiApplication>
#include <QMetaObject>
#include <QVariant>
#include <QJsonDocument>
#include <QJsonObject>
#include <QObject>
#include <QQuickItem>
#include <QQuickView>
#include <QQuickWindow>
#include <QSocketNotifier>
#include <QTimer>
#include <QtDebug>
#include <array>
#include <cerrno>
#include <memory>
#include <optional>
#include <sys/ioctl.h>
#include <sys/stat.h>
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

    // All reads and callbacks live on the rear process GUI thread. The raw fd
    // is closed before QQuickView / QGuiApplication teardown. Never register a
    // Qt input device or feed events to the front compositor.
    class RearTouch {
      public:
        explicit RearTouch(QObject *face)
            : m_face(face) {
            m_lifted.setSingleShot(true);
            m_lifted.setInterval(250);
            QObject::connect(&m_lifted, &QTimer::timeout, &m_lifted, [this] { begin(); });
        }
        ~RearTouch() {
            closeDevice();
        }

        void request(bool enabled) {
            if (enabled == m_requested)
                return;
            m_requested = enabled;
            closeDevice();
            if (!enabled)
                return;

            const QByteArray node = qgetenv("MARATHON_BACK_TOUCH");
            if (node != "/dev/input/titan2-back-touch") {
                qWarning() << "[SableRearScreen] touch-unavailable";
                return;
            }
            m_fd = ::open(node.constData(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
            if (m_fd < 0) {
                qWarning() << "[SableRearScreen] touch-unavailable";
                return;
            }
            std::array<char, 128> name{};
            struct stat           info{};
            input_absinfo         slot{}, x{}, y{};
            if (::fstat(m_fd, &info) < 0 || !S_ISCHR(info.st_mode) ||
                ::ioctl(m_fd, EVIOCGNAME(name.size() - 1), name.data()) < 0 ||
                QByteArray(name.data()) != "Hynitron cst92xx Touchscreen" ||
                ::ioctl(m_fd, EVIOCGABS(ABS_MT_SLOT), &slot) < 0 ||
                ::ioctl(m_fd, EVIOCGABS(ABS_MT_POSITION_X), &x) < 0 ||
                ::ioctl(m_fd, EVIOCGABS(ABS_MT_POSITION_Y), &y) < 0 || slot.minimum != 0 ||
                slot.maximum < 0 || slot.maximum >= SableRearTap::Decoder::MaxSlots ||
                x.maximum <= x.minimum || y.maximum <= y.minimum) {
                fail("touch-capability-mismatch");
                return;
            }

            // Refuse to read if another component has exclusive ownership.
            if (::ioctl(m_fd, EVIOCGRAB, 1) < 0) {
                fail("touch-grab-failed");
                return;
            }
            m_slots = slot.maximum + 1;
            m_x     = x;
            m_y     = y;
            begin();
        }

      private:
        // No partial gesture at acquisition: with fingers on the panel, as
        // when a ringing phone is picked up, wait until they are gone.
        void begin() {
            std::array<input_event, 64> old{};
            while (::read(m_fd, old.data(), sizeof(old)) > 0) {}
            input_absinfo                                        slot{};
            std::array<int, SableRearTap::Decoder::MaxSlots + 1> ids{};
            ids[0]           = ABS_MT_TRACKING_ID;
            const auto bytes = static_cast<unsigned long>(m_slots + 1) * sizeof(int);
            if (::ioctl(m_fd, EVIOCGABS(ABS_MT_SLOT), &slot) < 0 ||
                ::ioctl(m_fd, EVIOCGMTSLOTS(bytes), ids.data()) < 0) {
                fail("touch-state-unavailable");
                return;
            }
            for (int i = 1; i <= m_slots; ++i) {
                if (ids[static_cast<std::size_t>(i)] >= 0) {
                    m_lifted.start();
                    return;
                }
            }
            m_decoder.emplace(m_slots, slot.value, m_x.minimum, m_x.maximum, m_y.minimum,
                              m_y.maximum);
            if (m_decoder->failed()) {
                fail("touch-capability-mismatch");
                return;
            }
            m_notifier = std::make_unique<QSocketNotifier>(m_fd, QSocketNotifier::Read);
            QObject::connect(m_notifier.get(), &QSocketNotifier::activated, m_notifier.get(),
                             [this] { readEvents(); });
            qWarning() << "[SableRearScreen] touch-acquired exclusive=true";
        }

        void closeDevice() {
            m_lifted.stop();
            if (m_notifier)
                m_notifier->setEnabled(false);
            if (m_fd >= 0) {
                ::close(m_fd); // also releases EVIOCGRAB
                m_fd = -1;
                qWarning() << "[SableRearScreen] touch-closed";
            }
            m_decoder.reset();
        }

        void fail(const char *reason) {
            qWarning().noquote() << "[SableRearScreen]" << reason;
            closeDevice();
        }

        void readEvents() {
            if (!m_decoder || m_fd < 0)
                return;
            std::array<input_event, 64> events{};
            const ssize_t               size = ::read(m_fd, events.data(), sizeof(events));
            if (size < 0 && (errno == EAGAIN || errno == EINTR))
                return;
            if (size <= 0 || static_cast<std::size_t>(size) % sizeof(input_event) != 0) {
                fail("touch-disconnected");
                return;
            }
            const auto count = static_cast<std::size_t>(size) / sizeof(input_event);
            for (std::size_t i = 0; i < count; ++i) {
                const auto  &event = events[i];
                const qint64 at =
                    qint64(event.input_event_sec) * 1000 + event.input_event_usec / 1000;
                if (event.type == EV_ABS && event.code == ABS_MT_TRACKING_ID && event.value >= 0)
                    m_down = at;
                const auto tap = m_decoder->feed(event.type, event.code, event.value);
                if (m_decoder->failed()) {
                    fail("touch-sync-lost");
                    return;
                }
                if (tap)
                    QMetaObject::invokeMethod(m_face, "tapAt", Q_ARG(QVariant, QVariant(tap->x)),
                                              Q_ARG(QVariant, QVariant(tap->y)),
                                              Q_ARG(QVariant, QVariant(at - m_down)));
            }
        }

        QObject                             *m_face;
        int                                  m_fd    = -1;
        int                                  m_slots = 0;
        input_absinfo                        m_x{}, m_y{};
        QTimer                               m_lifted;
        bool                                 m_requested = false;
        qint64                               m_down      = 0; // as the events tell it, in ms
        std::optional<SableRearTap::Decoder> m_decoder;
        std::unique_ptr<QSocketNotifier>     m_notifier;
    };
}

int runBackScreen(int argc, char *argv[]) {
    // Also enforce isolation when launched directly, not just by Rust.
    qunsetenv("QT_QPA_GENERIC_PLUGINS");
    qunsetenv("QT_QPA_EVDEV_TOUCHSCREEN_PARAMETERS");
    qputenv("QT_QPA_FB_DISABLE_INPUT", "1");
    qputenv("QT_IM_MODULE", "none");
    QGuiApplication app(argc, argv);
    qWarning() << "[SableRearScreen] R2.7 isolated rear renderer";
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
    Touches   touches;
    RearTouch rearTouch(face);
    QObject::connect(face, SIGNAL(touched(QString)), &touches, SLOT(tell(QString)));

    const int flags = fcntl(STDIN_FILENO, F_GETFL);
    if (flags < 0 || fcntl(STDIN_FILENO, F_SETFL, flags | O_NONBLOCK) < 0)
        return 1;
    QByteArray      waiting;
    QSocketNotifier input(STDIN_FILENO, QSocketNotifier::Read);
    QObject::connect(&input, &QSocketNotifier::activated, &view, [&] {
        char          bytes[4096];
        const ssize_t size = read(STDIN_FILENO, bytes, sizeof bytes);
        if (size < 0 && (errno == EAGAIN || errno == EINTR))
            return;
        if (size <= 0) {
            input.setEnabled(false);
            rearTouch.request(false);
            // Without Qt's own end, which can crash while the screen still draws.
            // The kernel turns the screen off as its device closes.
            _exit(size == 0 ? 0 : 1);
        }
        waiting.append(bytes, size);
        if (waiting.size() > 65536) {
            rearTouch.request(false);
            input.setEnabled(false);
            QCoreApplication::exit(1);
            return;
        }
        // Keep only the newest display state, but honor every touch
        // revocation in the batch (including a brief front-screen wake).
        const qsizetype end = waiting.lastIndexOf('\n');
        if (end < 0)
            return;
        const auto lines = waiting.first(end).split('\n');
        waiting.remove(0, end + 1);
        QJsonObject content;
        for (const auto &line : lines) {
            QJsonParseError error;
            const auto      state = QJsonDocument::fromJson(line, &error);
            if (error.error != QJsonParseError::NoError || !state.isObject()) {
                rearTouch.request(false);
                input.setEnabled(false);
                QCoreApplication::exit(1);
                return;
            }
            content = state.object();
            if (!content.value(QStringLiteral("touchEnabled")).toBool(false))
                rearTouch.request(false);
        }
        // Close before publishing a state in which touch is forbidden.
        const bool touchEnabled = content.value(QStringLiteral("touchEnabled")).toBool(false);
        if (!touchEnabled)
            rearTouch.request(false);
        face->setProperty("content", content.toVariantMap());
        if (!view.isVisible()) {
            view.showFullScreen();
            qWarning() << "[SableRearScreen] frame-shown";
        }
        if (touchEnabled)
            rearTouch.request(true);
    });
    return QGuiApplication::exec();
}

#include "backscreen.moc"
