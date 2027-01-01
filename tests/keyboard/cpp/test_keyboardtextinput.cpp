#include <QDateTime>
#include <QDebug>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QInputMethod>
#include <QKeyEvent>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QScopedValueRollback>
#include <QSocketNotifier>
#include <QTemporaryDir>
#include <QWaylandKeymap>
#include <QWaylandQuickCompositor>
#include <QWaylandQuickItem>
#include <QWaylandQuickOutput>
#include <QWaylandSeat>
#include <QWaylandSurface>
#include <QWaylandTextInputManager>
#include <QWaylandTextInputManagerV3>
#include <QWaylandXdgShell>
#include <QTest>
#include <qpa/qwindowsysteminterface.h>

#include <array>
#include <cstdio>
#include <cstring>
#include <unistd.h>

#include "marathon-shell-native/src/words.cxxqt.h"
#include "services/inputcontext.h"
#include "src/wayland/sablekeypolicy.h"

namespace {
    bool traceKeys() {
        return qEnvironmentVariableIntValue("SABLE_KEYBOARD_WAYLAND_DEBUG") == 1;
    }

    // Observe delivery without consuming or rewriting the key.
    class ProbeItem : public QWaylandQuickItem {
      public:
        using QWaylandQuickItem::QWaylandQuickItem;

      protected:
        void keyPressEvent(QKeyEvent *event) override {
            if (traceKeys())
                qInfo() << "PROBE item press" << event->nativeScanCode() << event->key()
                        << event->text() << hasActiveFocus();
            QWaylandQuickItem::keyPressEvent(event);
        }

        void keyReleaseEvent(QKeyEvent *event) override {
            if (traceKeys())
                qInfo() << "PROBE item release" << event->nativeScanCode() << event->key()
                        << event->text() << hasActiveFocus();
            QWaylandQuickItem::keyReleaseEvent(event);
        }
    };

    class ClientKeyObserver : public QObject {
      protected:
        bool eventFilter(QObject *watched, QEvent *event) override {
            if (traceKeys() &&
                (event->type() == QEvent::KeyPress || event->type() == QEvent::KeyRelease)) {
                const auto *key = static_cast<QKeyEvent *>(event);
                qInfo() << "PROBE client key" << watched->metaObject()->className() << event->type()
                        << key->nativeScanCode() << key->key() << key->text();
            }
            return false;
        }
    };

    // Observe the same spontaneous window-key path as the shell, rather
    // than manufacturing a QKeyEvent and sending it directly to the seat.
    class RoutingCompositor : public QWaylandQuickCompositor {
      public:
        bool                      checkingPhysicalKeys = false;
        std::array<bool, 768 + 8> presses{};
        std::array<bool, 768 + 8> releases{};
        SableKeys::Router         router;

      protected:
        bool eventFilter(QObject *watched, QEvent *event) override {
            const bool press = event->type() == QEvent::KeyPress;
            if (checkingPhysicalKeys && (press || event->type() == QEvent::KeyRelease) &&
                event->spontaneous() && qobject_cast<QQuickWindow *>(watched)) {
                auto *key = static_cast<QKeyEvent *>(event);
                if (router.event(key->nativeScanCode(), press, key->isAutoRepeat(),
                                 {false, true, false}) != SableKeys::Action::Pass)
                    return true;
                const auto scan = key->nativeScanCode();
                if (traceKeys())
                    qInfo() << "PROBE router pass" << event->type() << scan << key->key()
                            << key->text();
                if (scan < presses.size())
                    (press ? presses : releases)[scan] = true;
            }
            return QWaylandQuickCompositor::eventFilter(watched, event);
        }
    };

    // InputMethodEngine's focusHints(), which the keyboard reads.
    class FocusHints : public QObject {
        Q_OBJECT

      public:
        Q_INVOKABLE int focusHints() const {
            return QInputMethod::queryFocusObject(Qt::ImHints, {}).toInt();
        }
    };
} // namespace

// The shell's keyboard typing into a Marathon app as on a device: the real
// MarathonKeyboard and InputContext in a Qt compositor, a Qt client with a
// TextEdit (Silica's TextArea) on text-input v2, and the shell's refresh of
// the keyboard whenever Qt reports the field's hints.
class TestKeyboardTextInput : public QObject {
    Q_OBJECT

    QTemporaryDir      m_runtime;
    RoutingCompositor *m_compositor = nullptr;
    QQuickWindow      *m_window     = nullptr;
    QWaylandQuickItem *m_item       = nullptr;
    QQmlEngine        *m_engine     = nullptr;
    QObject           *m_keyboard   = nullptr;
    FocusHints         m_hints;
    QProcess           m_app;
    QString            m_printed;
    QString            m_pendingClientLog;

    void               collectClientOutput() {
        const QString chunk = QString::fromUtf8(m_app.readAll());
        m_printed += chunk;
        if (!traceKeys())
            return;
        m_pendingClientLog += chunk;
        qsizetype end;
        while ((end = m_pendingClientLog.indexOf(u'\n')) >= 0) {
            const QString line = m_pendingClientLog.left(end);
            m_pendingClientLog.remove(0, end + 1);
            if (line.contains("wl_keyboard#") || line.contains("get_keyboard") ||
                line.contains("capabilities(") || line.contains("text_input") ||
                line.contains("FOCUSED") || line.contains("SET-ACK") || line.contains("TEXT[") ||
                line.contains("PROBE"))
                qInfo().noquote() << "PROBE protocol/client:" << line;
        }
    }

    QString clientText() const {
        const qsizetype start = m_printed.lastIndexOf(QLatin1String("TEXT["));
        if (start < 0)
            return {};
        const qsizetype end = m_printed.indexOf(QLatin1String("]END"), start);
        return end < 0 ? QString() : m_printed.mid(start + 5, end - start - 5);
    }

    static QString fieldText() {
        return QInputMethod::queryFocusObject(Qt::ImSurroundingText, {}).toString();
    }

    bool shifted() const {
        return m_keyboard->property("shifted").toBool();
    }

    void setField(const QString &text) {
        // Empty text is also clientText()'s initial value. A text comparison
        // alone can falsely complete before the child has processed RESET.
        const qsizetype  previousAcks = m_printed.count(QLatin1String("SET-ACK"));
        const QByteArray command      = ("SET " + text + "\n").toUtf8();
        QCOMPARE(m_app.write(command), qint64(command.size()));
        QTRY_VERIFY(m_printed.count(QLatin1String("SET-ACK")) > previousAcks);
        QTRY_COMPARE(clientText(), text);
        QTRY_COMPARE(fieldText(), text);
        QMetaObject::invokeMethod(m_keyboard, "hide");
        m_keyboard->setProperty("active", false);
        m_keyboard->setProperty("active", true);
    }

    // A key as the layout sends it: shifted letters come capitalised. Waits
    // for the app to report its text back, as a person's next tap does.
    void tap(const QString &keys) {
        for (const QChar c : keys) {
            if (c == u' ') {
                QMetaObject::invokeMethod(m_keyboard, "handleSpace");
            } else {
                const bool upper = shifted() || m_keyboard->property("capsLock").toBool();
                QMetaObject::invokeMethod(
                    m_keyboard, "handleKeyPress",
                    Q_ARG(QVariant, upper ? QString(c).toUpper() : QString(c)));
            }
            QTRY_COMPARE(fieldText(), clientText());
        }
    }

    // The next space is a separate tap, or the second of a double tap,
    // however long the app took to answer.
    void pause() {
        m_keyboard->setProperty("lastSpaceTime", 0);
    }

    void justTappedSpace() {
        m_keyboard->setProperty("lastSpaceTime", double(QDateTime::currentMSecsSinceEpoch()));
    }

  public slots:
    void textInputUpdated(Qt::InputMethodQueries queries) {
        if ((queries & Qt::ImHints) && m_keyboard->property("active").toBool())
            QMetaObject::invokeMethod(m_keyboard, "refreshFieldHints");
    }

  private slots:
    void initTestCase() {
        qputenv("XDG_RUNTIME_DIR", m_runtime.path().toLocal8Bit());
        const QByteArray socket = "marathon-test-keyboard";

        QWindowSystemInterface::setSynchronousWindowSystemEvents(true);
        m_compositor = new RoutingCompositor;
        m_compositor->setParent(this);
        m_compositor->setSocketName(socket);
        new QWaylandTextInputManager(m_compositor);
        new QWaylandTextInputManagerV3(m_compositor);
        auto *xdgShell = new QWaylandXdgShell(m_compositor);
        m_compositor->create();
        auto *keymap = m_compositor->defaultSeat()->keymap();
        keymap->setRules(QStringLiteral("evdev"));
        keymap->setModel(QStringLiteral("pc105"));
        keymap->setLayout(QStringLiteral("us"));
        m_window = new QQuickWindow;
        new QWaylandQuickOutput(m_compositor, m_window);
        m_window->resize(400, 700);
        m_window->show();
        m_window->requestActivate();
        m_window->installEventFilter(m_compositor);

        m_item = new ProbeItem(m_window->contentItem());
        m_item->setSize(QSizeF(400, 200));
        connect(xdgShell, &QWaylandXdgShell::toplevelCreated, m_item,
                [this](QWaylandXdgToplevel *toplevel, QWaylandXdgSurface *surface) {
                    m_item->setSurface(surface->surface());
                    toplevel->sendMaximized(QSize(400, 200));
                    m_item->takeFocus();
                });

        QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
        env.insert("WAYLAND_DISPLAY", QString::fromLatin1(socket));
        env.insert("QT_QPA_PLATFORM", "wayland");
        env.insert("QT_WAYLAND_SHELL_INTEGRATION", "xdg-shell");
        env.insert("QT_IM_MODULE", "wayland");
        env.insert("QT_QUICK_BACKEND", "software");
        env.insert("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1");
        env.insert("QT_FORCE_STDERR_LOGGING", "1");
        if (traceKeys())
            env.insert("WAYLAND_DEBUG", "client");
        m_app.setProcessEnvironment(env);
        m_app.setProcessChannelMode(QProcess::MergedChannels);
        connect(&m_app, &QProcess::readyRead, this, &TestKeyboardTextInput::collectClientOutput);
        m_app.start(QCoreApplication::applicationFilePath(), {QStringLiteral("--app")});
        QTRY_COMPARE(QGuiApplication::focusObject(), m_item);
        QTRY_VERIFY2(m_printed.contains(QLatin1String("FOCUSED")), qPrintable(m_printed));

        // The keyboard learns what is typed: into a fresh place each run.
        static QTemporaryDir config;
        qputenv("XDG_CONFIG_HOME", config.path().toUtf8());
        qmlRegisterType<InputContext>("MarathonOS.Shell", 1, 0, "InputContext");
        qmlRegisterSingletonType<marathon::Dictionary>(
            "MarathonOS.Shell", 1, 0, "Dictionary",
            [](QQmlEngine *, QJSEngine *) -> QObject * { return new marathon::Dictionary(); });
        qmlRegisterSingletonType<marathon::DomainSuggestions>(
            "MarathonOS.Shell", 1, 0, "DomainSuggestions",
            [](QQmlEngine *, QJSEngine *) -> QObject * {
                return new marathon::DomainSuggestions();
            });
        m_engine                  = new QQmlEngine(this);
        const QStringList imports = qEnvironmentVariable("MARATHON_TEST_QML_IMPORTS").split(u':');
        for (const QString &path : imports)
            m_engine->addImportPath(path);
        m_engine->rootContext()->setContextProperty("InputMethodEngine", &m_hints);
        QQmlComponent component(m_engine,
                                QUrl::fromLocalFile(QStringLiteral(MARATHON_KEYBOARD_QML)));
        m_keyboard = component.createWithInitialProperties({{"y", 200}});
        QVERIFY2(m_keyboard, qPrintable(component.errorString()));
        qobject_cast<QQuickItem *>(m_keyboard)->setParentItem(m_window->contentItem());

        // As WaylandCompositor::handleTextInputUpdate and MarathonShell.qml do.
        const QList<QWaylandCompositorExtension *> extensions =
            m_compositor->defaultSeat()->extensions();
        for (QWaylandCompositorExtension *ext : extensions) {
            if (QByteArray(ext->metaObject()->className()) == "QWaylandTextInput")
                connect(ext, SIGNAL(updateInputMethod(Qt::InputMethodQueries)), this,
                        SLOT(textInputUpdated(Qt::InputMethodQueries)));
        }
    }

    void cleanupTestCase() {
        m_app.kill();
        m_app.waitForFinished();
    }

    void physicalLettersReachWaylandClient() {
        setField(QString());
        m_item->takeFocus();
        m_compositor->defaultSeat()->setKeyboardFocus(m_item->surface());
        QTRY_COMPARE(QGuiApplication::focusObject(), m_item);
        QTRY_COMPARE(m_compositor->defaultSeat()->keyboardFocus(), m_item->surface());
        QTRY_VERIFY(m_item->surface() && m_item->surface()->hasContent());
        m_compositor->processWaylandEvents();
        if (traceKeys())
            qInfo() << "PROBE initial focus" << m_item->hasActiveFocus() << m_window->isActive()
                    << m_item->surface() << m_compositor->defaultSeat()->keyboardFocus();

        const QScopedValueRollback<bool> checking(m_compositor->checkingPhysicalKeys, true);
        m_compositor->presses.fill(false);
        m_compositor->releases.fill(false);
        const unsigned scans[] = {30, 48, 46, 32, 18, 33, 34, 35, 23, 36, 37, 38, 50,
                                  49, 24, 25, 16, 19, 31, 20, 22, 47, 17, 45, 21, 44};
        QString        expected;
        for (unsigned i = 0; i < 26; ++i) {
            const unsigned scan = SableKeys::scan(scans[i]);
            // Use the proven Shell_SymControl fixture's native scan-code
            // injection. Qt maps the scan through the seat's XKB keymap.
            for (auto type : {QEvent::KeyPress, QEvent::KeyRelease}) {
                QWindowSystemInterface::handleExtendedKeyEvent(m_window, type, 0, Qt::NoModifier,
                                                               scan, 0, 0);
                // Qt queues wl_keyboard messages. Unlike the real shell's event
                // loop, QTest's polling need not reach aboutToBlock; explicitly
                // dispatch and flush, as the passing Shell_SymControl fixture does.
                m_compositor->processWaylandEvents();
            }
            QTRY_VERIFY2(m_compositor->presses[scan] && m_compositor->releases[scan],
                         "The native press/release did not pass the routing policy");
            expected += QChar::fromLatin1(char('a' + i));
            // Pump the same server and Qt queues until the client reports
            // the letter, rather than treating the server send as delivery.
            QElapsedTimer delivery;
            delivery.start();
            while (clientText() != expected && delivery.elapsed() < 5000) {
                m_compositor->processWaylandEvents();
                QTest::qWait(10);
            }
            if (clientText() != expected && traceKeys()) {
                qInfo() << "PROBE ordinary path failed" << expected << clientText();
                // Independent diagnostic only. This never satisfies the
                // ordinary-path assertion and is disabled in the full suite.
                const QString before = clientText();
                auto         *seat   = m_compositor->defaultSeat();
                if (seat->keyboardFocus() == m_item->surface()) {
                    qInfo() << "PROBE raw seat control (b), before" << before;
                    seat->sendKeyPressEvent(SableKeys::scan(48));
                    seat->sendKeyReleaseEvent(SableKeys::scan(48));
                    m_compositor->processWaylandEvents();
                    QTest::qWait(500);
                    qInfo() << "PROBE raw seat control, after" << clientText();
                }
                QFAIL("Ordinary physical path failed; raw seat control is diagnostic only");
            }
            QCOMPARE(clientText(), expected);
            QTRY_COMPARE(fieldText(), expected);
        }
    }

    void capitalisesOnlyAtSentenceStart() {
        setField(QStringLiteral("Test note: buy milk, eggs and coffee on Friday."));
        tap(QStringLiteral(" "));
        QVERIFY(shifted());
        tap(QStringLiteral("teh "));
        QCOMPARE(clientText(),
                 QStringLiteral("Test note: buy milk, eggs and coffee on Friday. The "));
        QVERIFY(!shifted());
        tap(QStringLiteral("hello "));
        QVERIFY(!shifted());
        QCOMPARE(clientText(),
                 QStringLiteral("Test note: buy milk, eggs and coffee on Friday. The hello "));
    }

    void slowDoubleSpaceStaysMidSentence() {
        setField(QString());
        tap(QStringLiteral("buy milk "));
        pause();
        tap(QStringLiteral(" "));
        QVERIFY(!shifted());
        tap(QStringLiteral("eggs"));
        QCOMPARE(clientText(), QStringLiteral("Buy milk  eggs"));
    }

    void doubleSpaceEndsSentence() {
        setField(QString());
        tap(QStringLiteral("buy milk "));
        justTappedSpace();
        tap(QStringLiteral(" "));
        QVERIFY(shifted());
        tap(QStringLiteral("eggs"));
        QCOMPARE(clientText(), QStringLiteral("Buy milk. Eggs"));
    }

    void keepsCapitalsOfCorrectedWord() {
        setField(QString());
        tap(QStringLiteral("note "));
        QMetaObject::invokeMethod(m_keyboard, "handleShift");
        QMetaObject::invokeMethod(m_keyboard, "handleShift");
        QVERIFY(m_keyboard->property("capsLock").toBool());
        tap(QStringLiteral("teh "));
        QCOMPARE(clientText(), QStringLiteral("Note THE "));
    }
};

// --app: a Qt Wayland client with one focused TextEdit. It prints its text
// and takes "SET <text>" lines on stdin.
int main(int argc, char **argv) {
    if (argc == 2 && std::strcmp(argv[1], "--app") == 0) {
        QGuiApplication   app(argc, argv);
        ClientKeyObserver observer;
        if (traceKeys())
            app.installEventFilter(&observer);
        QQmlApplicationEngine engine;
        engine.loadData(R"(
            import QtQuick
            Window {
                width: 400; height: 200; visible: true
                TextEdit {
                    objectName: "field"
                    anchors.fill: parent
                    focus: true
                    onActiveFocusChanged: if (activeFocus) console.info("FOCUSED")
                    onTextChanged: console.info("TEXT[" + text + "]END")
                }
            }
        )");
        QObject        *field = engine.rootObjects().constFirst()->findChild<QObject *>("field");
        QSocketNotifier input(STDIN_FILENO, QSocketNotifier::Read);
        QObject::connect(&input, &QSocketNotifier::activated, field, [field]() {
            char       line[4096];
            const auto n = read(STDIN_FILENO, line, sizeof(line) - 1);
            if (n <= 0)
                return;
            QString text = QString::fromUtf8(line, n).chopped(1);
            if (!text.startsWith(QLatin1String("SET ")))
                return;
            text = text.mid(4);
            field->setProperty("text", text);
            field->setProperty("cursorPosition", text.size());
            std::printf("TEXT[%s]END\nSET-ACK\n",
                        field->property("text").toString().toUtf8().constData());
            std::fflush(stdout);
            if (traceKeys())
                qInfo() << "PROBE reset focus" << field->property("activeFocus")
                        << QGuiApplication::focusWindow();
        });
        return QGuiApplication::exec();
    }
    QGuiApplication       app(argc, argv);
    TestKeyboardTextInput test;
    return QTest::qExec(&test, argc, argv);
}

#include "test_keyboardtextinput.moc"
