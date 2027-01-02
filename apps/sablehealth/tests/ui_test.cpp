// SPDX-License-Identifier: Apache-2.0
#include "HealthModel.h"
#include "LiveFixtures.h"
#include "AccountHarness.h"
#include <atomic>
#include <QTemporaryFile>
#include <QDir>
#include <QDebug>
#include <QElapsedTimer>
#include <QFile>
#include <QStandardPaths>
#include <QScopeGuard>
#include <QFont>
#include <QGuiApplication>
#include <QImage>
#include <QJSValue>
#include <QQmlApplicationEngine>
#include <QQmlError>
#include <QQuickItem>
#include <QQuickItemGrabResult>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QtTest>
#include <QTemporaryDir>
#include <memory>

namespace {
    bool             useTestAccount = false;
    std::atomic_int  refreshCalls{0};
    std::atomic_bool changingSnapshots{false};
}
class UiTest final : public QObject {
    Q_OBJECT
    std::unique_ptr<QQmlApplicationEngine> m_engine;
    QQuickWindow                          *m_window = nullptr;
    QObject                               *m_health = nullptr;
    HealthModel                           *m_model  = nullptr;
    QStringList                            m_qmlWarnings;

    // Wayland activation is compositor-controlled. Only the programmatic
    // visual route may use exposure instead of focus; input tests still need focus.
    static bool physicalVisualRoute() {
        return qEnvironmentVariableIsSet("SABLEHEALTH_PHYSICAL_ROUTE") &&
            QGuiApplication::platformName() == QStringLiteral("wayland") &&
            (QByteArray(QTest::currentTestFunction()) == QByteArrayLiteral("deviceVisualRoutes") ||
             QByteArray(QTest::currentTestFunction()) ==
                 QByteArrayLiteral("sharedSnapshotNavigation") ||
             QByteArray(QTest::currentTestFunction()) ==
                 QByteArrayLiteral("sourcesShowSafeFailureDetails"));
    }

    bool load(GoogleHealth::Summary summary = {}) {
        m_engine.reset();
        HealthModel::seedSession(std::move(summary));
        m_engine = std::make_unique<QQmlApplicationEngine>();
        connect(m_engine.get(), &QQmlEngine::warnings, this,
                [this](const QList<QQmlError> &warnings) {
                    for (const auto &warning : warnings)
                        m_qmlWarnings.append(warning.toString());
                });
        m_engine->load(QUrl(QStringLiteral("qrc:/qt/qml/Sable/Health/Main.qml")));
        if (m_engine->rootObjects().size() != 1)
            return false;
        m_window = qobject_cast<QQuickWindow *>(m_engine->rootObjects().first());
        if (!m_window)
            return false;
        m_health = m_window->findChild<QObject *>("healthApp");
        m_model  = m_engine->singletonInstance<HealthModel *>(
            qmlTypeId("Sable.Health", 1, 0, "HealthModel"));
        m_window->resize(549, 549);
        if (!m_health || !m_model)
            return false;
        if (!physicalVisualRoute()) {
            m_window->requestActivate();
            return true;
        }
        // The shell owns placement and focus. Require a real exposed, settled
        // viewport, rather than the offscreen test's fixed 549px active window.
        // Observe exposure continuously, so a transient initial expose is not
        // mistaken for a usable physical surface.
        QElapsedTimer exposedSince;
        QSize         viewport;
        const bool    settled = QTest::qWaitFor(
            [&] {
                const auto size = m_window->size();
                if (!m_window->isExposed() || size.width() < 240 || size.height() < 240 ||
                    m_health->property("width").toInt() != size.width() ||
                    m_health->property("height").toInt() != size.height()) {
                    exposedSince.invalidate();
                    return false;
                }
                if (!exposedSince.isValid() || viewport != size) {
                    viewport = size;
                    exposedSince.start();
                }
                return exposedSince.elapsed() >= 300;
            },
            10000);
        if (!settled)
            qWarning() << "UI_EVIDENCE_VIEWPORT_NOT_SETTLED" << m_window->size() << "exposed"
                       << m_window->isExposed();
        return settled;
    }

    bool fixture(bool enabled) {
        const auto current = m_health->property("page").toString();
        return load(enabled ? liveFixture() : GoogleHealth::Summary{}) && page(current);
    }

    bool page(const QString &name) {
        return QMetaObject::invokeMethod(m_health, "openPage", Q_ARG(QVariant, name));
    }

    static QQuickItem *findItem(QQuickItem *root, const QString &name) {
        if (root->objectName() == name)
            return root;
        for (auto child : root->childItems()) {
            if (auto found = findItem(child, name))
                return found;
        }
        return nullptr;
    }

    QQuickItem *item(const char *name) {
        return findItem(m_window->contentItem(), QString::fromLatin1(name));
    }

    static QObject *background(QObject *control) {
        return control->property("background").value<QObject *>();
    }

    static QColor backgroundColor(QObject *control) {
        const auto object = background(control);
        return object ? object->property("color").value<QColor>() : QColor();
    }

    static QVariantList samples(QObject *chart) {
        const auto value = chart->property("samples");
        return value.canConvert<QJSValue>() ? value.value<QJSValue>().toVariant().toList() :
                                              value.toList();
    }

    bool revealEvidenceItem(QQuickItem *target) {
        auto scroll = item("pageScroll");
        if (!scroll || !target || !target->isVisible())
            return false;
        QTest::qWait(30); // Allow the page layout to settle.
        const double offset =
            target->mapToItem(scroll, QPointF()).y() + scroll->property("contentY").toDouble();
        const double limit =
            qMax(0.0, scroll->property("contentHeight").toDouble() - scroll->height());
        if (!scroll->setProperty("contentY", qBound(0.0, offset, limit)))
            return false;
        return QTest::qWaitFor(
            [scroll, target] {
                const auto y = target->mapToItem(scroll, QPointF()).y();
                return y >= -1 && y < scroll->height() && target->isVisible();
            },
            2000);
    }

    static bool nonUniformFrame(const QImage &frame) {
        if (frame.isNull())
            return false;
        const auto first = frame.pixel(0, 0);
        for (int y = 0; y < frame.height(); y += qMax(1, frame.height() / 32))
            for (int x = 0; x < frame.width(); x += qMax(1, frame.width() / 32))
                if (frame.pixel(x, y) != first)
                    return true;
        return false;
    }

    // The Wayland compositor may schedule a different number of render turns
    // per page. Wait for two matching, nonempty frames, with a bounded budget.
    // On Wayland only, use an asynchronous grab of the actual exposed window's
    // scene as a fallback; neither path uses desktop or offscreen screenshots.
    bool stableCapture(const QString &name, const QString &folder, bool physical, bool sceneGrab) {
        QElapsedTimer timer;
        timer.start();
        QImage    previous;
        int       attempts = 0, nullFrames = 0, uniformFrames = 0, changedFrames = 0;
        const int budget = physical ? 6000 : 1200;
        while (timer.elapsed() < budget) {
            if (physical && !m_window->isExposed()) {
                previous = QImage();
                QTest::qWait(100);
                continue;
            }
            ++attempts;
            QImage frame;
            if (sceneGrab) {
                auto grab = m_window->contentItem()->grabToImage();
                if (grab && QTest::qWaitFor([&grab] { return !grab->image().isNull(); }, 1000)) {
                    frame = grab->image();
                }
            } else {
                frame = m_window->grabWindow();
            }
            if (frame.isNull()) {
                ++nullFrames;
                previous = QImage();
            } else if (physical && !nonUniformFrame(frame)) {
                ++uniformFrames;
                previous = QImage();
            } else if (!previous.isNull() && frame == previous) {
                if ((!physical || m_window->isExposed()) && QDir().mkpath(folder) &&
                    frame.save(folder + '/' + name + ".png")) {
                    if (physical)
                        qInfo().noquote()
                            << QStringLiteral("UI_EVIDENCE_CAPTURE %1 %2 %3x%4 attempts=%5 ms=%6")
                                   .arg(name,
                                        sceneGrab ? QStringLiteral("exposed-wayland-scene") :
                                                    QStringLiteral("wayland-window"))
                                   .arg(frame.width())
                                   .arg(frame.height())
                                   .arg(attempts)
                                   .arg(timer.elapsed());
                    return true;
                }
                qWarning().noquote() << "UI_EVIDENCE_SAVE_OR_EXPOSURE_FAILED" << name;
                return false;
            } else {
                if (!previous.isNull())
                    ++changedFrames;
                previous = frame;
            }
            m_window->requestUpdate();
            QTest::qWait(physical ? 120 : 40);
        }
        qInfo().noquote() << "UI_EVIDENCE_UNSTABLE" << name << (sceneGrab ? "scene" : "window")
                          << "attempts" << attempts << "null" << nullFrames << "uniform"
                          << uniformFrames << "changed" << changedFrames << "exposed"
                          << m_window->isExposed() << "window" << m_window->size() << "lastFrame"
                          << previous.size() << "ms" << timer.elapsed();
        return false;
    }

    bool snapshot(const QString &name) {
        const auto folder   = qEnvironmentVariable("SABLEHEALTH_UI_EVIDENCE");
        const bool physical = physicalVisualRoute();
        if (folder.isEmpty())
            return !physical;
        if (physical && !QTest::qWaitFor([this] { return m_window->isExposed(); }, 10000)) {
            qWarning().noquote() << "UI_EVIDENCE_WINDOW_NOT_EXPOSED" << name;
            return false;
        }
        if (!QTest::qWaitFor(
                [this] {
                    return m_health->property("width").toInt() == m_window->width() &&
                        m_health->property("height").toInt() == m_window->height();
                },
                2000)) {
            qWarning().noquote() << "UI_EVIDENCE_VIEWPORT_MISMATCH" << name << m_window->size()
                                 << m_health->property("width") << m_health->property("height");
            return false;
        }
        // Give route layout and the scene graph a render turn before gathering evidence.
        m_window->requestUpdate();
        QTest::qWait(physical ? 120 : 30);
        if (stableCapture(name, folder, physical, false))
            return true;
        // A failed window readback is not a skipped route. The fallback must
        // render the same actual exposed Wayland app and meet the same gate.
        return physical && stableCapture(name, folder, true, true);
    }

    void verifyPresentation(const QString &route, bool keyboard) {
        const bool dashboard = route == "Dashboard";
        const bool range     = route == "Trends" || route == "History";
        const bool data =
            dashboard || range || route == "Sleep" || route == "Move" || route == "Vitals";
        QVERIFY(!item("dayToolbar") && !item("quickDay0") && !item("quickDay1"));
        auto toolbar = item("presentationToolbar");
        QVERIFY(toolbar);
        QCOMPARE(toolbar->isVisible(), data);
        if (!data)
            return;
        const auto prefix = range ? QStringLiteral("history") : route.toLower();
        auto       graph  = item(qPrintable(prefix + "GraphMode"));
        auto       text   = item(qPrintable(prefix + "TextMode"));
        QVERIFY(graph && text);
        auto scroll = item("pageScroll");
        QVERIFY(scroll);
        for (auto *button : {graph, text}) {
            QVERIFY(button->isVisible() && button->isEnabled());
            QVERIFY(button->width() >= 48 && button->height() >= 48);
            QVERIFY(button->width() <= 100);
            QVERIFY(button->property("selectionControl").toBool());
            QTRY_VERIFY(button->mapToItem(scroll, QPointF()).y() >= -1);
            QTRY_VERIFY(button->mapToItem(scroll, QPointF()).y() + button->height() <=
                        scroll->height() + 1);
        }
        QVERIFY(toolbar->width() <= scroll->width() * 0.55);
        const auto original   = m_model->recordDate();
        const auto inViewport = [scroll](QQuickItem *visual) {
            if (!visual || !visual->isVisible())
                return false;
            const auto top = visual->mapToItem(scroll, QPointF()).y();
            return qMin(top + visual->height(), scroll->height()) - qMax(top, 0.0) >= 16;
        };
        if (range) {
            for (const int days : {7, 30, 90}) {
                auto period = item(qPrintable(QStringLiteral("historyDays%1").arg(days)));
                QVERIFY(period && period->isVisible());
                QVERIFY(period->width() >= 48 && period->height() >= 48);
                QTRY_VERIFY(period->mapToItem(scroll, QPointF()).y() >= 0);
                QTRY_VERIFY(period->mapToItem(scroll, QPointF()).y() + period->height() <=
                            scroll->height() + 1);
            }
            auto previous = item("historyPreviousDay");
            QVERIFY(previous);
            QCOMPARE(previous->isVisible(), route == "History");
        }
        auto select = [&](QQuickItem *button, bool visual) {
            if (keyboard) {
                button->forceActiveFocus(Qt::TabFocusReason);
                QTest::keyClick(m_window, Qt::Key_Return);
            } else
                QVERIFY(QMetaObject::invokeMethod(button, "clicked"));
            QTRY_VERIFY(button->property("selected").toBool());
            if (dashboard) {
                auto cards = item("dashboardCards");
                QVERIFY(cards);
                for (const auto id : {0, 3}) {
                    auto card = findItem(cards, QStringLiteral("metricCard%1").arg(id));
                    QVERIFY(card);
                    QCOMPARE(card->property("showGraph").toBool(), visual);
                }
                auto steps = findItem(cards, QStringLiteral("metricCard0"));
                QVERIFY(steps);
                auto sleep = findItem(cards, QStringLiteral("metricCard3"));
                QVERIFY(sleep);
                auto ring = findItem(steps, QStringLiteral("stepsGoalRing"));
                QVERIFY(ring);
                auto stages = findItem(sleep, QStringLiteral("sleepChronologyStrip"));
                QVERIFY(stages);
                QTRY_COMPARE(ring->isVisible(), visual);
                QTRY_COMPARE(stages->isVisible(), visual);
                if (visual)
                    QTRY_VERIFY(inViewport(ring));
            } else if (route == "Sleep") {
                QCOMPARE(item("sleepTransitionGraph")->isVisible(), visual);
                if (visual)
                    QTRY_VERIFY(inViewport(item("sleepTransitionGraph")));
                QVERIFY(item("sleepPeriod0") && item("sleepPeriod0")->isVisible());
            } else if (range) {
                QCOMPARE(item("rangeChart")->isVisible(), visual);
                QCOMPARE(item("historyTextRows")->isVisible(), !visual);
                if (visual)
                    QTRY_VERIFY(inViewport(item("rangePlot")));
            } else {
                auto chart = item(route == "Move" ? "stepsHistory" : "restingHistory");
                QVERIFY(chart);
                QCOMPARE(chart->property("showGraph").toBool(), visual);
                auto plot = chart->findChild<QQuickItem *>("historyPlot");
                QVERIFY(plot);
                QCOMPARE(plot->isVisible(), visual);
                if (visual)
                    QTRY_VERIFY(inViewport(plot));
            }
            QCOMPARE(m_model->recordDate(), original);
        };
        select(text, false);
        select(graph, true);
    }

  private slots:
    void init() {
        m_qmlWarnings.clear();
        QFile::remove(Preferences::path());
        // All explicitly allowlisted physical visual tests load their own
        // fixture. Avoid creating and destroying an unused blank Wayland
        // surface immediately before the real fixture.
        if (physicalVisualRoute())
            return;
        QVERIFY(load());
        QTRY_VERIFY(m_window->isActive());
        QTRY_COMPARE(m_health->property("width").toDouble(), 549.0);
    }

    void cleanup() {
        m_engine.reset();
        useTestAccount    = false;
        changingSnapshots = false;
        m_window          = nullptr;
        m_health          = nullptr;
        m_model           = nullptr;
        QVERIFY2(m_qmlWarnings.isEmpty(), qPrintable(m_qmlWarnings.join('\n')));
    }

    void historyPopupBackAndSavedLayout() {
        QVERIFY(fixture(true));
        QVERIFY(page("History"));
        QTRY_COMPARE(m_model->rangeRows().size(), 7);
        auto picker = item("historyMetricPicker");
        QVERIFY(picker);
        picker->forceActiveFocus(Qt::TabFocusReason);
        QTest::keyClick(m_window, Qt::Key_Space);
        auto popup = picker->property("popup").value<QObject *>();
        QVERIFY(popup);
        QTRY_VERIFY(popup->property("visible").toBool());
        QTest::keyClick(m_window, Qt::Key_Back);
        QTRY_VERIFY(!popup->property("visible").toBool());
        QCOMPARE(m_health->property("page").toString(), QStringLiteral("History"));
        QTest::keyClick(m_window, Qt::Key_Back);
        QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Trends"));
        QVERIFY(page("Settings"));
        QVERIFY(QMetaObject::invokeMethod(m_health, "moveWidget", Q_ARG(QVariant, 0),
                                          Q_ARG(QVariant, 1)));
        QVERIFY(QMetaObject::invokeMethod(m_health, "chooseStyle", Q_ARG(QVariant, 1),
                                          Q_ARG(QVariant, 0)));
        QVERIFY(page("Help"));
        QTest::keyClick(m_window, Qt::Key_Back);
        QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Settings"));
        auto save = item("saveButton");
        QVERIFY(save);
        save->forceActiveFocus();
        QTest::keyClick(m_window, Qt::Key_Return);
        QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Dashboard"));
        QCOMPARE(m_model->dashboardSlots(), QVariantList({1, 0, 3, 5}));
        QCOMPARE(m_model->dashboardStyles(), QVariantList({0, 0, 1, 0}));
        m_model->setAppearance("Dark");
        QVERIFY(load());
        QCOMPARE(m_model->appearance(), QStringLiteral("Dark"));
        QCOMPARE(m_model->dashboardSlots(), QVariantList({1, 0, 3, 5}));
        QVERIFY(m_model->metaObject()->indexOfProperty("demo") < 0);
        QVERIFY(page("Settings"));
        QVERIFY(QMetaObject::invokeMethod(m_health, "moveWidget", Q_ARG(QVariant, 0),
                                          Q_ARG(QVariant, 1)));
        QVERIFY(page("Dashboard"));
        QCOMPARE(m_model->dashboardSlots(), QVariantList({1, 0, 3, 5}));
    }

    void historyGraphSelectsDatesAndKeepsGapsAndNegativeValues() {
        using GoogleHealth::Status;
        GoogleHealth::Summary summary{QDate::currentDate(), {{13, {Status::Available, 9950}}}};
        summary.range.query = {13, 7, true};
        summary.range.end   = summary.date;
        for (int i = 0; i < 7; ++i)
            summary.range.points.append(
                {summary.date.addDays(i - 6),
                 (i % 2 == 0 && i != 0) ? GoogleHealth::Metric{} :
                                          GoogleHealth::Metric{Status::Available, 9950 + i * 10}});
        QVERIFY(load(summary));
        QVERIFY(page("History"));
        auto analytics = item("historyAnalyticsCaption");
        QVERIFY(analytics);
        QTRY_VERIFY(analytics->property("text").toString().contains("Summary withheld"));
        QVERIFY(!item("historyAnalyticsValues")->isVisible());
        auto chart = item("rangeChart");
        QVERIFY(chart);
        QTRY_VERIFY(chart->property("lower").toDouble() < 0);
        chart->forceActiveFocus();
        QTest::keyClick(m_window, Qt::Key_Home);
        QTRY_COMPARE(chart->property("selectedIndex").toInt(), 0);
        QTest::keyClick(m_window, Qt::Key_Right);
        QTest::keyClick(m_window, Qt::Key_Right);
        QTRY_COMPARE(chart->property("selectedIndex").toInt(), 2);
        auto value = item("rangeSelectedValue");
        QVERIFY(value);
        QTRY_VERIFY(value->property("text").toString().contains(QString::fromUtf8("—")));
        QTest::keyClick(m_window, Qt::Key_End);
        QTRY_COMPARE(chart->property("selectedIndex").toInt(), 6);
        auto plot = item("rangePlot");
        QVERIFY(plot);
        auto grab = plot->grabToImage();
        QVERIFY(grab);
        QTRY_VERIFY(!grab->image().isNull());
        const auto   image = grab->image();
        const double lower = chart->property("lower").toDouble(),
                     upper = chart->property("upper").toDouble();
        const int    x     = qRound(3.5 * image.width() / 7.0);
        const int    y     = qRound(
            (plot->height() - 5 - (-0.36 - lower) / (upper - lower) * (plot->height() - 10)) *
            image.height() / plot->height());
        bool marker = false;
        for (int dy = -3; dy <= 3; ++dy)
            for (int dx = -3; dx <= 3; ++dx) {
                const auto color = image.pixelColor(qBound(0, x + dx, image.width() - 1),
                                                    qBound(0, y + dy, image.height() - 1));
                marker = marker || (color.blue() > color.red() + 20 && color.blue() > 100);
            }
        QVERIFY2(marker, "An isolated, unselected reading must remain visible between gaps");
        QVERIFY(snapshot("synthetic-negative-history-with-gap"));
    }

    void historyWindowsAtSupportedSizesAndThemes() {
        QVERIFY(fixture(true));
        QVERIFY(page("History"));
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            for (const auto &theme : {QStringLiteral("Light"), QStringLiteral("Dark")}) {
                m_model->setAppearance(theme);
                for (const int days : {7, 30, 90}) {
                    auto period = item(qPrintable(QStringLiteral("historyDays%1").arg(days)));
                    QVERIFY(period);
                    const auto oldDays = m_model->rangeDays();
                    period->forceActiveFocus();
                    QTest::keyClick(m_window, Qt::Key_Return);
                    QTRY_COMPARE(m_model->rangeDays(), days);
                    if (oldDays != days)
                        QVERIFY(m_model->rangeRows().isEmpty());
                    QVERIFY(period->width() >= 48 && period->height() >= 48);
                    auto records             = liveFixture();
                    records.range.query.days = days;
                    records.range.points.clear();
                    for (int i = 0; i < days; ++i)
                        records.range.points.append({records.date.addDays(i + 1 - days),
                                                     {GoogleHealth::Status::Available, 100 + i}});
                    QVERIFY(load(records));
                    m_window->resize(size);
                    QVERIFY(page("History"));
                    QTRY_COMPARE(m_model->rangeRows().size(), days);
                }
                QVERIFY(snapshot(QStringLiteral("history-90-%1x%2-%3")
                                     .arg(size.width())
                                     .arg(size.height())
                                     .arg(theme)));
                QVERIFY(page("Settings"));
                auto up = item("moveWidgetUp1");
                QVERIFY(up);
                QVERIFY(up->width() >= 48 && up->height() >= 48);
                QVERIFY(snapshot(QStringLiteral("layout-%1x%2-%3")
                                     .arg(size.width())
                                     .arg(size.height())
                                     .arg(theme)));
                QVERIFY(page("History"));
            }
        }
    }

    void nativeBack_data() {
        QTest::addColumn<int>("key");
        QTest::addColumn<Qt::KeyboardModifiers>("modifiers");
        QTest::newRow("XF86Back") << int(Qt::Key_Back) << Qt::KeyboardModifiers(Qt::NoModifier);
        QTest::newRow("AltLeft") << int(Qt::Key_Left) << Qt::KeyboardModifiers(Qt::AltModifier);
        QTest::newRow("Escape") << int(Qt::Key_Escape) << Qt::KeyboardModifiers(Qt::NoModifier);
    }

    void nativeBack() {
        QFETCH(int, key);
        QFETCH(Qt::KeyboardModifiers, modifiers);
        for (const auto &name : {"Settings", "Sources", "Sleep", "Move", "Vitals", "Trends"}) {
            QVERIFY(page(QString::fromLatin1(name)));
            QTRY_COMPARE(m_health->property("page").toString(), QString::fromLatin1(name));
            QTest::keyClick(m_window, Qt::Key(key), modifiers);
            QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Dashboard"));
            QVERIFY(m_window->title().endsWith("Dashboard"));
            QVERIFY(m_window->isVisible());
        }
    }

    void enterTabSpaceAndFocusScroll() {
        auto sources  = item("sourcesButton");
        auto settings = item("settingsButton");
        QVERIFY(sources && settings);
        sources->forceActiveFocus(Qt::TabFocusReason);
        QTest::keyClick(m_window, Qt::Key_Return);
        QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Sources"));
        QTest::keyClick(m_window, Qt::Key_Tab);
        QTRY_VERIFY(settings->hasActiveFocus());
        QTest::keyClick(m_window, Qt::Key_Enter);
        QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Settings"));
        auto picker = item("dashboardPicker0");
        auto save   = item("saveButton");
        auto scroll = item("pageScroll");
        QVERIFY(picker && save && scroll);
        QVERIFY(!item("demoButton"));
        picker->forceActiveFocus(Qt::TabFocusReason);
        QTest::keyClick(m_window, Qt::Key_Space);
        QTest::keyClick(m_window, Qt::Key_Back);
        QTRY_VERIFY(scroll->property("contentHeight").toDouble() > scroll->height());
        save->forceActiveFocus(Qt::TabFocusReason);
        QTRY_VERIFY(scroll->property("contentY").toDouble() > 0);
        const auto top = save->mapToItem(scroll, QPointF()).y();
        QVERIFY(top >= -1 && top + save->height() <= scroll->height() + 1);
        QTest::keyClick(m_window, Qt::Key_Backtab, Qt::ShiftModifier);
        QTRY_VERIFY(!save->hasActiveFocus());
    }

    void themedSelectorsAndPopupBack() {
        QVERIFY(page("Settings"));
        auto picker = item("dashboardPicker0");
        QVERIFY(picker);
        for (const auto &appearance : {"Dark", "Light"}) {
            QVERIFY(m_health->setProperty("appearance", appearance));
            const QColor surface(QString::fromLatin1(appearance) == "Dark" ? "#141414" : "#FFFFFF");
            QTRY_COMPARE(backgroundColor(picker), surface);
            picker->forceActiveFocus(Qt::TabFocusReason);
            QTest::keyClick(m_window, Qt::Key_Space);
            auto popup = picker->property("popup").value<QObject *>();
            QVERIFY(popup);
            QTRY_VERIFY(popup->property("visible").toBool());
            QTRY_COMPARE(backgroundColor(popup), surface);
            QTest::keyClick(m_window, Qt::Key_Back);
            QTRY_VERIFY(!popup->property("visible").toBool());
            QCOMPARE(m_health->property("page").toString(), QStringLiteral("Settings"));
            QVERIFY(snapshot(QString::fromLatin1(appearance).toLower() + "-settings"));
        }
        for (int slot = 1; slot < 4; ++slot) {
            const auto pickerName = QStringLiteral("dashboardPicker%1").arg(slot).toLatin1();
            auto       other      = item(pickerName.constData());
            QVERIFY(other);
            auto popup = other->property("popup").value<QObject *>();
            QVERIFY(popup);
            other->forceActiveFocus(Qt::TabFocusReason);
            QTest::keyClick(m_window, Qt::Key_Space);
            QTRY_VERIFY(popup->property("visible").toBool());
            QTest::keyClick(m_window, Qt::Key_Back);
            QTRY_VERIFY(!popup->property("visible").toBool());
            QCOMPARE(m_health->property("page").toString(), QStringLiteral("Settings"));
        }
        QVERIFY(page("Dashboard"));
        QVERIFY(!item("quickSync"));
        QVERIFY(!item("historySync"));
        QVERIFY(!item("quickDay0") && !item("quickDay1"));
        QVERIFY(!item("demoButton"));
    }

    void currentDayWithoutTabs() {
        for (const auto &route :
             {"Dashboard", "Sleep", "Move", "Vitals", "Trends", "History", "Sources", "Settings"}) {
            QVERIFY(page(route));
            QVERIFY(!item("dayToolbar") && !item("quickDay0") && !item("quickDay1"));
            QCOMPARE(m_model->recordDayOffset(), 0);
            QCOMPARE(m_model->recordDate(), QDate::currentDate().toString(Qt::ISODate));
        }
        QVERIFY(!m_model->busy());
        QVERIFY(page("Sources"));
        QVERIFY(!item("recordDay0") && !item("recordDay1"));
        QVERIFY(snapshot("sources-today-synthetic"));
    }

    void clientPanel_data() {
        QTest::addColumn<QSize>("size");
        QTest::addColumn<QString>("appearance");
        QTest::newRow("compact-dark") << QSize(411, 411) << QStringLiteral("Dark");
        QTest::newRow("square-light") << QSize(549, 549) << QStringLiteral("Light");
        QTest::newRow("tall-dark") << QSize(432, 960) << QStringLiteral("Dark");
    }

    void clientPanel() {
        QFETCH(QSize, size);
        QFETCH(QString, appearance);
        m_window->resize(size);
        QVERIFY(m_health->setProperty("appearance", appearance));
        QVERIFY(page("Sources"));
        auto connect = item("connectGoogleButton");
        auto panel   = item("googleClientPanel");
        auto path    = item("googleClientPath");
        auto proceed = item("continueGoogleButton");
        auto cancel  = item("cancelGoogleButton");
        QVERIFY(connect && panel && path && proceed && cancel);
        const auto windows = QGuiApplication::topLevelWindows().size();
        const auto open    = [&] {
            connect->forceActiveFocus(Qt::TabFocusReason);
            QTest::keyClick(m_window, Qt::Key_Return);
        };
        open();
        QTRY_VERIFY(panel->isVisible() && path->hasActiveFocus());
        QCOMPARE(path->property("text").toString(), m_model->defaultGoogleClientPath());
        QVERIFY(m_window->title().endsWith("Connect Google Health"));
        QVERIFY(!m_model->connected() && !m_model->busy());
        QCOMPARE(QGuiApplication::topLevelWindows().size(), windows);
        const QColor surface(appearance == "Dark" ? "#141414" : "#FFFFFF");
        QTRY_COMPARE(backgroundColor(path), surface);
        // Tab and cancellation prove input stays in the existing window.
        QTest::keyClick(m_window, Qt::Key_Tab);
        QTRY_VERIFY(proceed->hasActiveFocus());
        QTest::keyClick(m_window, Qt::Key_Tab);
        QTRY_VERIFY(cancel->hasActiveFocus());
        QTest::keyClick(m_window, Qt::Key_Space);
        QTRY_VERIFY(!panel->isVisible() && connect->hasActiveFocus());
        QVERIFY(!m_model->connected() && !m_model->busy());
        QCOMPARE(m_health->property("page").toString(), QStringLiteral("Sources"));
        for (const auto key : {Qt::Key_Back, Qt::Key_Escape}) {
            open();
            QTRY_VERIFY(panel->isVisible());
            QTest::keyClick(m_window, key);
            QTRY_VERIFY(!panel->isVisible());
            QCOMPARE(m_health->property("page").toString(), QStringLiteral("Sources"));
            QVERIFY(m_window->title().endsWith("Sources"));
        }
        open();
        QTRY_VERIFY(panel->isVisible());
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        QVERIFY(path->setProperty("text", directory.filePath("missing-client.json")));
        QVERIFY(
            snapshot("client-panel-" + appearance.toLower() + '-' + QString::number(size.width())));
        proceed->forceActiveFocus(Qt::TabFocusReason);
        QTest::keyClick(m_window, Qt::Key_Return);
        QTRY_VERIFY(!panel->isVisible());
        QVERIFY(!m_model->connected() && !m_model->busy());
        QVERIFY(m_model->sessionStatus().contains("client"));
        QCOMPARE(QGuiApplication::topLevelWindows().size(), windows);
        QTest::keyClick(m_window, Qt::Key_Back);
        QTRY_COMPARE(m_health->property("page").toString(), QStringLiteral("Dashboard"));
    }

    void liveRecordsAndMissingGraphs() {
        for (const auto &route : {QStringLiteral("Move"), QStringLiteral("Vitals")}) {
            QVERIFY(load());
            QVERIFY(page(route));
            const auto name  = route == "Move" ? "stepsHistory" : "restingHistory";
            auto       chart = item(name);
            QVERIFY(chart);
            QVERIFY(samples(chart).isEmpty());
            auto plot = chart->findChild<QQuickItem *>("historyPlot");
            QVERIFY(plot && !plot->isVisible());
            QVERIFY(fixture(true));
            QVERIFY(m_health->setProperty("appearance", "Dark"));
            chart = item(name);
            QVERIFY(chart);
            QTRY_COMPARE(samples(chart).size(), 7);
            plot = chart->findChild<QQuickItem *>("historyPlot");
            QTRY_VERIFY(plot->isVisible());
            auto label = chart->findChild<QObject *>("historyValues");
            QVERIFY(label && label->property("text").toString().startsWith("Google Health"));
            QVERIFY(snapshot("dark-live-fixture-" + route.toLower()));
            QVERIFY(fixture(false));
            QTRY_VERIFY(samples(item(name)).isEmpty());
        }
    }

    void compactLiveStageTotals() {
        GoogleHealth::Summary summary{QDate(2026, 12, 25),
                                      {{2, {GoogleHealth::Status::Available, 462}}}};
        summary.descriptions[3] =
            QString::fromUtf8("Awake 17m · Light 4h 42m · Deep 1h 24m · REM 1h 36m");
        QVERIFY(load(summary));
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            QTRY_COMPARE(m_health->property("width").toInt(), size.width());
            for (const auto &appearance : {QStringLiteral("Dark"), QStringLiteral("Light")}) {
                QVERIFY(m_health->setProperty("appearance", appearance));
                for (const auto &screen : {QStringLiteral("Dashboard"), QStringLiteral("Sleep")}) {
                    QVERIFY(page(screen));
                    auto container =
                        screen == "Dashboard" ? m_window->contentItem() : item("detailCards");
                    QVERIFY(container);
                    auto card = findItem(container, QStringLiteral("metricCard3"));
                    QVERIFY(card);
                    auto label = card->findChild<QQuickItem *>("metricValue");
                    QVERIFY(label);
                    QTRY_VERIFY(label->isVisible());
                    QCOMPARE(label->property("font").value<QFont>().pixelSize(), 14);
                    QCOMPARE(label->property("text").toString(), summary.descriptions[3]);
                    QTRY_VERIFY(label->height() > 0 && label->height() < 100);
                    QVERIFY(label->property("contentWidth").toDouble() <= label->width() + 1);
                    QVERIFY(snapshot("stage-totals-" + screen.toLower() + '-' +
                                     appearance.toLower() + '-' + QString::number(size.width())));
                }
            }
        }
    }

    void multipleTemperaturesStayCompact() {
        GoogleHealth::Metric metric{GoogleHealth::Status::Multiple};
        metric.readings         = {9950, 10025};
        metric.recordCount      = 3;
        metric.missingBaselines = 1;
        GoogleHealth::Summary summary{QDate(2026, 12, 25), {{13, metric}}};
        QVERIFY(load(summary));
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            QTRY_COMPARE(m_health->property("width").toInt(), size.width());
            for (const auto &appearance : {QStringLiteral("Dark"), QStringLiteral("Light")}) {
                QVERIFY(m_health->setProperty("appearance", appearance));
                QVERIFY(page("Vitals"));
                auto container = item("detailCards");
                QVERIFY(container);
                auto card = findItem(container, QStringLiteral("metricCard13"));
                QVERIFY(card);
                auto label = card->findChild<QQuickItem *>("metricValue");
                QVERIFY(label);
                QTRY_VERIFY(label->isVisible() && label->height() > 0);
                QCOMPARE(label->property("font").value<QFont>().pixelSize(), 14);
                QVERIFY(label->property("text").toString().contains("-0.90"));
                QVERIFY(label->property("text").toString().contains("0.45"));
                QVERIFY(label->height() < 100);
                QVERIFY(label->property("contentWidth").toDouble() <= label->width() + 1);
                auto scroll = item("pageScroll");
                QVERIFY(scroll);
                QTest::qWait(30);
                QVERIFY(scroll->setProperty(
                    "contentY",
                    qMax(0.0, scroll->property("contentHeight").toDouble() - scroll->height())));
                QTest::qWait(30);
                QVERIFY(snapshot("temperature-multiple-" + appearance.toLower() + '-' +
                                 QString::number(size.width())));
            }
        }
    }

    void identityFailureRemainsReadableAndConnectAvailable() {
        auto account = m_model->findChild<NativeAccount *>();
        QVERIFY(account);
        const auto message =
            QStringLiteral("Google Health account could not be verified · Google request timed out "
                           "· response headers received · attempt 2/2 · 30s");
        account->stateChanged(message);
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            QTRY_COMPARE(m_health->property("width").toInt(), size.width());
            for (const auto &appearance : {QStringLiteral("Dark"), QStringLiteral("Light")}) {
                QVERIFY(m_health->setProperty("appearance", appearance));
                QVERIFY(page("Sources"));
                auto status = item("connectionStatus");
                QVERIFY(status);
                QTRY_COMPARE(status->property("text").toString(), message);
                QVERIFY(status->height() > 0);
                QVERIFY(status->property("contentWidth").toDouble() <= status->width() + 1);
                auto button = item("connectGoogleButton");
                QVERIFY(button);
                QVERIFY(button->isVisible() && button->isEnabled());
                QVERIFY(!m_model->connected() && !m_model->sessionActive());
                QVERIFY(snapshot("identity-error-" + appearance.toLower() + '-' +
                                 QString::number(size.width())));
            }
        }
    }

    void sourcesShowSafeFailureDetails() {
        using namespace GoogleHealth;
        Summary summary{QDate(2026, 12, 25),
                        {{9, {Status::Held, -1, false, Issue::InvalidResponse}}}};
        summary.metrics[9].check = Check::SessionTime;
        summary.sourceState      = SourceState::Partial;
        summary.sourceFailures.insert(9, {Issue::InvalidResponse, 0, Check::SessionTime});
        summary.metrics[13] = {Status::Missing, -1, false, Issue::NoMatchingRecordDate};
        summary.metrics[13].temperatureDateFiltered = true;
        summary.sourceTemperatureDateFiltered       = true;
        QVERIFY(load(summary));
        QVERIFY(page("Sources"));
        auto label = item("syncIssues");
        QVERIFY(label);
        QTRY_VERIFY(label->isVisible());
        QCOMPARE(label->property("text").toString(), m_model->syncIssues());
        QVERIFY(label->property("text").toString().contains("session-time"));
        QCOMPARE(label->property("text").toString().count("Records outside selected date excluded"),
                 2);
        QCOMPARE(label->property("textFormat").toInt(), 0);
        if (physicalVisualRoute())
            QTRY_VERIFY_WITH_TIMEOUT(m_window->isExposed(), 10000);
        m_model->clearSession();
        QTRY_VERIFY(!label->isVisible());
        if (physicalVisualRoute())
            QTRY_VERIFY_WITH_TIMEOUT(m_window->isExposed(), 10000);
    }

    void syntheticOriginCardsWrapAndStaySeparate() {
        GoogleHealth::Summary summary{QDate(2026, 12, 25),
                                      {{2, {GoogleHealth::Status::Available, 420}}}};
        summary.sourceState      = GoogleHealth::SourceState::Complete;
        summary.origins          = {{"Apple Health · <b>Synthetic</b>", {2, 4}, 2},
                                    {"Fitbit · Synthetic tracker", {2}, 1}};
        summary.sleepRecords     = {{"Apple Health · <b>Synthetic</b>", "23:00 – 07:00", 420, true},
                                    {"Fitbit · Synthetic tracker", "23:20 – 07:20", 400, false}};
        summary.sourceCategories = 8;
        summary.sourceRecordCount = 3;
        summary.metrics[2].origin = QStringLiteral("Apple Health · ") + QString(80, 'W');
        QVERIFY(load(summary));
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            QTRY_COMPARE(m_health->property("width").toInt(), size.width());
            for (const auto &appearance : {QStringLiteral("Dark"), QStringLiteral("Light")}) {
                QVERIFY(m_health->setProperty("appearance", appearance));
                for (const auto &screen : {QStringLiteral("Sources"), QStringLiteral("Sleep")}) {
                    QVERIFY(page(screen));
                    if (screen == "Sleep") {
                        auto metrics = item("detailCards");
                        QVERIFY(metrics);
                        auto metric = findItem(metrics, QStringLiteral("metricCard2"));
                        QVERIFY(metric);
                        auto caption = metric->findChild<QQuickItem *>("metricDetail");
                        QVERIFY(caption);
                        QTRY_VERIFY(caption->height() > 0);
                        QCOMPARE(caption->property("textFormat").toInt(), 0);
                        QTRY_VERIFY(caption->property("contentWidth").toDouble() <=
                                    caption->width() + 1);
                    }
                    const char *name = screen == "Sources" ? "originGroup0" : "sleepOrigin0";
                    QTRY_VERIFY(item(name));
                    auto card  = item(name);
                    auto title = card->findChild<QQuickItem *>("originTitle");
                    QVERIFY(title);
                    QCOMPARE(title->property("textFormat").toInt(),
                             0); // Text.PlainText; provider markup is literal.
                    QVERIFY(title->property("text").toString().contains("<b>Synthetic</b>"));
                    QVERIFY(title->property("contentWidth").toDouble() <= title->width() + 1);
                    QVERIFY(card->height() > 0);
                    auto scroll = item("pageScroll");
                    QVERIFY(scroll);
                    QTest::qWait(30);
                    QVERIFY(scroll->setProperty(
                        "contentY",
                        qMax(0.0,
                             scroll->property("contentHeight").toDouble() - scroll->height())));
                    QTest::qWait(30);
                    QVERIFY(snapshot("origins-" + screen.toLower() + '-' + appearance.toLower() +
                                     '-' + QString::number(size.width())));
                }
            }
        }
        QVERIFY(m_model->metaObject()->indexOfProperty("demo") < 0);
        QTRY_VERIFY(item("sleepOrigin0"));
        m_model->clearSession();
        QTRY_VERIFY(!item("sleepOrigin0"));
    }

    void sleepChronologyModesAndHistoryText() {
        auto records            = liveFixture();
        records.primaryTimeline = timelineFixture();
        records.sleepRecords    = {
            {"Synthetic primary", "23:00 – 04:00", 240, true, records.primaryTimeline},
            {"Synthetic other", "01:00 – 02:00", 60, false}};
        QVERIFY(load(records));
        m_model->setStepGoal(4000);
        auto dashboard = item("dashboardCards");
        QVERIFY(dashboard);
        auto steps = findItem(dashboard, QStringLiteral("metricCard0"));
        QVERIFY(steps);
        auto sleep = findItem(dashboard, QStringLiteral("metricCard3"));
        QVERIFY(sleep);
        auto ring = findItem(steps, QStringLiteral("stepsGoalRing"));
        QVERIFY(ring);
        auto strip = findItem(sleep, QStringLiteral("sleepChronologyStrip"));
        QVERIFY(strip);
        QTRY_VERIFY(ring->isVisible());
        QTRY_VERIFY(strip->isVisible());
        if (auto otherStrip = findItem(steps, QStringLiteral("sleepChronologyStrip")))
            QVERIFY(!otherStrip->isVisible());
        QVERIFY(!item("stepsSparkline"));
        QVERIFY(page("Sleep"));
        auto picker = item("sleepSessionPicker");
        QVERIFY(picker);
        QTRY_COMPARE(picker->property("count").toInt(), 3);
        QTRY_COMPARE(picker->property("currentIndex").toInt(), 0);
        QTRY_COMPARE(picker->property("currentText").toString(), QStringLiteral("Primary sleep"));
        QTRY_VERIFY(item("sleepTransitionGraph") && item("sleepTransitionGraph")->isVisible());
        QVERIFY(item("sleepPeriod0"));
        for (const auto &mode :
             {"sleepChartDonut", "sleepChartStacked", "sleepChartTimeline", "sleepTextMode"}) {
            auto button = item(mode);
            QVERIFY(button);
            button->forceActiveFocus(Qt::TabFocusReason);
            QTest::keyClick(m_window, Qt::Key_Return);
            QTRY_VERIFY(button->property("selected").toBool());
            const QString modeName = QString::fromLatin1(mode);
            const bool    timeline = modeName == QStringLiteral("sleepChartTimeline");
            const bool    text     = modeName == QStringLiteral("sleepTextMode");
            auto          lanes    = item("sleepTransitionGraph");
            QVERIFY(lanes);
            auto distribution = item("sleepDistribution");
            QVERIFY(distribution);
            QTRY_COMPARE(lanes->isVisible(), timeline);
            QTRY_COMPARE(distribution->isVisible(), !timeline && !text);
            QVERIFY(revealEvidenceItem(text ? item("sleepPeriod0") :
                                              (timeline ? lanes : distribution)));
            QVERIFY(snapshot(QString("synthetic-") + mode));
        }
        QVERIFY(!item("sleepTransitionGraph")->isVisible());
        auto screen = item("sleepScreen");
        QVERIFY(screen);
        QVERIFY(screen->setProperty("session", 1));
        QTRY_COMPARE(picker->property("currentIndex").toInt(), 2);
        QTRY_COMPARE(picker->property("currentText").toString(),
                     QStringLiteral("Synthetic other · 01:00 – 02:00"));
        QTRY_VERIFY(item("sleepTimelineUnavailable")->isVisible());
        QTRY_VERIFY(!item("detailCards")->isVisible());
        QTRY_VERIFY(!item("sleepPeriod0"));
        QVERIFY(screen->setProperty("session", 0));
        QTRY_COMPARE(picker->property("currentIndex").toInt(), 1);
        QTRY_COMPARE(picker->property("currentText").toString(),
                     QStringLiteral("Synthetic primary · 23:00 – 04:00"));
        QTRY_VERIFY(item("sleepPeriod0"));
        QVERIFY(page("History"));
        auto textMode = item("historyTextMode");
        QVERIFY(textMode);
        textMode->forceActiveFocus();
        QTest::keyClick(m_window, Qt::Key_Return);
        QTRY_VERIFY(item("historyTextRows")->isVisible());
        QVERIFY(!item("rangeChart")->isVisible());
        QVERIFY(snapshot("synthetic-history-text"));
        QVERIFY(!item("historySync"));
        m_model->clearSession();
        QVERIFY(page("Sleep"));
        QTRY_VERIFY(!item("sleepPeriod0"));
        QVERIFY(m_model->sleepTimeline().isEmpty());
    }

    void refreshKeyboardAndPull() {
        useTestAccount = true;
        refreshCalls   = 0;
        QVERIFY(load());
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write(R"({"installed":{"client_id":"synthetic.apps.googleusercontent.com"}})");
        client.flush();
        m_model->connectGoogle(QUrl::fromLocalFile(client.fileName()));
        QTRY_VERIFY(m_model->connected() && !m_model->busy());
        for (const auto &name : {"Dashboard", "Sleep", "Move", "Vitals", "Trends", "History"}) {
            QVERIFY(page(name));
            QTRY_VERIFY(!m_model->busy());
            const int before = refreshCalls.load();
            QTest::keyClick(m_window, Qt::Key_R);
            QTRY_COMPARE(refreshCalls.load(), before + 1);
            QTRY_VERIFY(!m_model->busy());
        }
        for (const auto &name : {"Dashboard", "Sleep", "Move", "Vitals", "Trends", "History"}) {
            QVERIFY(page(name));
            auto scroll = item("pageScroll");
            QVERIFY(scroll);
            QTRY_VERIFY(!m_model->busy());
            QTRY_VERIFY(scroll->property("atYBeginning").toBool());
            QTRY_VERIFY(!scroll->property("moving").toBool());
            const auto from     = scroll->mapToScene(QPointF(scroll->width() / 2, 12)).toPoint();
            const int  distance = int(scroll->height()) - 24;
            QVERIFY(distance > 100);
            const auto before = refreshCalls.load();
            QTest::mousePress(m_window, Qt::LeftButton, Qt::NoModifier, from);
            for (int i = 1; i <= 8; ++i)
                QTest::mouseMove(m_window, from + QPoint(0, distance * i / 8), 15);
            QTRY_VERIFY(m_health->property("refreshArmed").toBool());
            QTest::mouseRelease(m_window, Qt::LeftButton, Qt::NoModifier,
                                from + QPoint(0, distance));
            QTRY_COMPARE(refreshCalls.load(), before + 1);
            QTRY_VERIFY(!m_model->busy());
            QTRY_VERIFY(!scroll->property("moving").toBool());
        }
        QVERIFY(page("Sources"));
        QVERIFY(!item("quickSync") && !item("historySync"));
        auto sync = item("syncNowButton");
        QVERIFY(sync && sync->isVisible());
        const int sourceBefore = refreshCalls.load();
        sync->forceActiveFocus();
        QTest::keyClick(m_window, Qt::Key_Return);
        QTRY_COMPARE(refreshCalls.load(), sourceBefore + 1);
        QTRY_VERIFY(!m_model->busy());
        const int idle = refreshCalls.load();
        QTest::keyClick(m_window, Qt::Key_R);
        QTest::qWait(150);
        QCOMPARE(refreshCalls.load(), idle);
        auto disconnect = item("disconnectButton");
        QVERIFY(disconnect && disconnect->isVisible());
        auto dialog = m_window->findChild<QObject *>("disconnectDialog");
        QVERIFY(dialog);
        auto message =
            qobject_cast<QQuickItem *>(dialog->property("contentItem").value<QObject *>());
        QVERIFY(message);
        QCOMPARE(message->objectName(), QStringLiteral("disconnectMessage"));
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            QTRY_COMPARE(m_health->property("width").toInt(), size.width());
            for (const auto &theme : {QStringLiteral("Light"), QStringLiteral("Dark")}) {
                m_model->setAppearance(theme);
                disconnect->forceActiveFocus();
                QTest::keyClick(m_window, Qt::Key_Return);
                QTRY_VERIFY(dialog->property("visible").toBool());
                QTRY_VERIFY(message->width() > 0 && message->height() > 0);
                QTRY_VERIFY(message->property("contentWidth").toDouble() <= message->width() + 1);
                QTRY_VERIFY(message->property("contentHeight").toDouble() <= message->height() + 1);
                QTRY_VERIFY(dialog->property("height").toDouble() <= m_window->height());
                QVERIFY(snapshot(QStringLiteral("disconnect-%1x%2-%3")
                                     .arg(size.width())
                                     .arg(size.height())
                                     .arg(theme)));
                QTest::keyClick(m_window, Qt::Key_Escape);
                QTRY_VERIFY(!dialog->property("visible").toBool());
                QVERIFY(m_model->connected());
            }
        }
        disconnect->forceActiveFocus();
        QTest::keyClick(m_window, Qt::Key_Return);
        QTRY_VERIFY(dialog->property("visible").toBool());
        QVERIFY(QMetaObject::invokeMethod(dialog, "accept"));
        QTRY_VERIFY(!dialog->property("visible").toBool());
        QTRY_VERIFY(!m_model->connected() && !m_model->sessionActive());
    }

    void sharedSnapshotNavigation() {
        useTestAccount    = true;
        changingSnapshots = true;
        refreshCalls      = 0;
        QVERIFY(load());
        if (physicalVisualRoute())
            QTRY_VERIFY_WITH_TIMEOUT(m_window->isExposed(), 10000);
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write(R"({"installed":{"client_id":"synthetic.apps.googleusercontent.com"}})");
        client.flush();
        m_model->connectGoogle(QUrl::fromLocalFile(client.fileName()));
        QTRY_VERIFY(m_model->connected() && !m_model->busy() && m_model->sessionActive());
        QCOMPARE(refreshCalls.load(), 1);

        auto assertCard = [&](const char *container, int id) {
            auto root = item(container);
            QVERIFY(root);
            auto card = findItem(root, QStringLiteral("metricCard%1").arg(id));
            QVERIFY(card);
            auto label = card->findChild<QQuickItem *>("metricValue");
            QVERIFY(label);
            QTRY_COMPARE(label->property("text").toString(),
                         m_model->metric(id).value("value").toString());
            QVERIFY(label->isVisible());
        };
        auto verifyPages = [&] {
            QVERIFY(page("Dashboard"));
            assertCard("dashboardCards", 0);
            QVERIFY(page("Sleep"));
            assertCard("detailCards", 2);
            QTRY_VERIFY(item("sleepPeriod0") && item("sleepPeriod0")->isVisible());
            QVERIFY(page("Move"));
            assertCard("detailCards", 0);
            auto steps = item("stepsHistory");
            QVERIFY(steps);
            QTRY_COMPARE(samples(steps), m_model->history(0));
            QVERIFY(page("Vitals"));
            assertCard("detailCards", 1);
            auto heart = item("restingHistory");
            QVERIFY(heart);
            QTRY_COMPARE(samples(heart), m_model->history(1));
            QVERIFY(page("Trends"));
            QTRY_VERIFY(!m_model->busy());
            QCOMPARE(m_model->rangeEndDate(), QDate::currentDate().toString(Qt::ISODate));
            QTRY_COMPARE(m_model->rangeRows().size(), 7);
            QVERIFY(!steps->isVisible() && !heart->isVisible());
            QVERIFY(page("Sources"));
            auto count = item("syncCoverage");
            QVERIFY(count && count->isVisible());
            QTRY_VERIFY(count->property("text").toString().contains("Origins: 8 of 8"));
        };
        verifyPages();
        QCOMPARE(refreshCalls.load(), 1);
        const auto today = m_model->metric(0).value("value");
        // Daily screens share the current date; historical selection is independent.
        QVERIFY(page("Dashboard"));
        QVERIFY(!item("quickDay0") && !item("quickDay1"));
        QCOMPARE(m_model->recordDayOffset(), 0);
        verifyPages();
        QCOMPARE(refreshCalls.load(), 1);

        // One sync from Sources updates every retained screen, without a per-screen fetch.
        auto sync = item("syncNowButton");
        QVERIFY(sync && sync->isVisible());
        QVERIFY(QMetaObject::invokeMethod(sync, "clicked"));
        QTRY_VERIFY(!m_model->busy());
        QCOMPARE(refreshCalls.load(), 2);
        QVERIFY(m_model->metric(0).value("value") != today);
        verifyPages();
        QCOMPARE(refreshCalls.load(), 2);
        for (int round = 0; round < 4; ++round) {
            QVERIFY(page("Vitals"));
            const int before = refreshCalls.load();
            QVERIFY(QMetaObject::invokeMethod(m_health, "refreshView"));
            QVERIFY(page("Sleep"));
            QTest::qWait(20);
            QVERIFY(page("Move"));
            QTest::qWait(20);
            QVERIFY(page("Vitals"));
            QTRY_VERIFY(!m_model->busy());
            QTRY_COMPARE(refreshCalls.load(), before + 1);
            assertCard("detailCards", 1);
            auto chart = item("restingHistory");
            QVERIFY(chart);
            QTRY_COMPARE(samples(chart), m_model->history(1));
            m_window->requestUpdate();
            QTest::qWait(30);
        }
    }

    void presentationAndDateContract() {
        auto records            = liveFixture();
        records.primaryTimeline = timelineFixture();
        QVERIFY(load(records));
        m_model->setStepGoal(4000);
        for (const auto &size : {QSize(411, 411), QSize(549, 549), QSize(432, 960)}) {
            m_window->resize(size);
            QTRY_COMPARE(m_health->property("width").toInt(), size.width());
            for (const auto &theme : {"Light", "Dark"}) {
                m_model->setAppearance(theme);
                for (const auto &route : {"Dashboard", "Sleep", "Move", "Vitals", "Trends",
                                          "History", "Sources", "Settings"}) {
                    QVERIFY(page(route));
                    verifyPresentation(route, true);
                }
            }
        }
        QVERIFY(page("Dashboard"));
        const auto saved = m_model->dashboardSlots();
        auto       text  = item("dashboardTextMode");
        QVERIFY(text);
        QTest::mouseClick(
            m_window, Qt::LeftButton, Qt::NoModifier,
            text->mapToScene(QPointF(text->width() / 2, text->height() / 2)).toPoint());
        QTRY_COMPARE(m_model->dashboardStyles(), QVariantList({0, 0, 0, 0}));
        QVERIFY(load(records));
        QCOMPARE(m_model->dashboardSlots(), saved);
        QCOMPARE(m_model->dashboardStyles(), QVariantList({0, 0, 0, 0}));
        QVERIFY(page("Trends"));
        auto previous = item("historyPreviousDay");
        QVERIFY(previous && !previous->isVisible());
        for (const auto days : {30, 90, 7}) {
            auto period = item(qPrintable(QStringLiteral("historyDays%1").arg(days)));
            QVERIFY(period && period->isVisible());
            QVERIFY(QMetaObject::invokeMethod(period, "clicked"));
            QCOMPARE(m_model->rangeDays(), days);
        }
        const auto selectedDay = m_model->recordDate();
        QVERIFY(page("History"));
        QVERIFY(previous->isVisible());
        QVERIFY(QMetaObject::invokeMethod(previous, "clicked"));
        QCOMPARE(m_model->rangeDayOffset(), 1);
        QCOMPARE(m_model->recordDate(), selectedDay);
        QVERIFY(page("Trends"));
        QCOMPARE(m_model->rangeDayOffset(), 0);
        QCOMPARE(m_model->recordDate(), selectedDay);
    }

    void compactGraphPointerAndGaps() {
        auto records            = liveFixture();
        records.primaryTimeline = timelineFixture();
        const auto gap          = GoogleHealth::MissingHistoryReading;
        records.history[0]      = {100, gap, 0, gap, 250, gap, 500};
        records.history[1]      = {60, gap, 63, gap, 61, gap, 62};
        QVERIFY(load(records));
        m_model->setStepGoal(0);
        QTRY_VERIFY(m_window->isActive());
        for (const auto &route : {"Dashboard", "Sleep", "Move", "Vitals", "Trends"}) {
            QVERIFY(page(route));
            const auto prefix = QString::fromLatin1(route) == "Trends" ?
                QStringLiteral("history") :
                QString::fromLatin1(route).toLower();
            for (const auto &suffix : {"TextMode", "GraphMode"}) {
                auto button = item(qPrintable(prefix + suffix));
                QVERIFY(button);
                QTest::mouseClick(
                    m_window, Qt::LeftButton, Qt::NoModifier,
                    button->mapToScene(QPointF(button->width() / 2, button->height() / 2))
                        .toPoint());
                QTRY_VERIFY(button->property("selected").toBool());
            }
            if (QString::fromLatin1(route) == "Dashboard") {
                auto cards = item("dashboardCards");
                QVERIFY(cards);
                auto steps = findItem(cards, QStringLiteral("metricCard0"));
                QVERIFY(steps);
                auto sleep = findItem(cards, QStringLiteral("metricCard3"));
                QVERIFY(sleep);
                QTRY_VERIFY(findItem(steps, QStringLiteral("stepGraphUnavailable"))->isVisible());
                auto strip = findItem(sleep, QStringLiteral("sleepChronologyStrip"));
                QVERIFY(strip);
                QTRY_VERIFY(strip->isVisible());
                auto scroll = item("pageScroll");
                QVERIFY(scroll);
                QTRY_VERIFY(strip->mapToItem(scroll, QPointF()).y() + 8 < scroll->height());
            }
            const bool move = QString::fromLatin1(route) == "Move";
            if (!move && QString::fromLatin1(route) != "Vitals")
                continue;
            auto chart = item(move ? "stepsHistory" : "restingHistory");
            QVERIFY(chart);
            auto plot = chart->findChild<QQuickItem *>("historyPlot");
            QVERIFY(plot);
            QTRY_VERIFY(plot->isVisible());
            const auto data = m_model->history(move ? 0 : 1);
            QCOMPARE(data.size(), 7);
            QVERIFY(!data[1].isValid() && !data[3].isValid());
            QCOMPARE(data[2].toLongLong(), move ? 0 : 63);
            auto label = chart->findChild<QObject *>("historyValues");
            QVERIFY(label);
            QVERIFY(label->property("text").toString().contains("—"));
            // Inspect painted pixels, not merely a visible Canvas. Known gap
            // column must be blank, known observed column must contain marks.
            m_window->requestUpdate();
            QTest::qWait(80);
            auto grab = plot->grabToImage();
            QVERIFY(grab);
            QTRY_VERIFY(!grab->image().isNull());
            const auto image = grab->image();
            const auto marks = [&image](int day) {
                int       count  = 0;
                const int center = (2 * day + 1) * image.width() / 14;
                for (int x = qMax(0, center - 3); x <= qMin(image.width() - 1, center + 3); ++x)
                    for (int y = 0; y < image.height(); ++y) {
                        const auto c = image.pixelColor(x, y);
                        if (c.alpha() > 128 && c.blue() > c.red() + 20 && c.blue() > 100)
                            ++count;
                    }
                return count;
            };
            QVERIFY(marks(4) > 0);
            QCOMPARE(marks(3), 0);
        }
    }

    void enlargedTextControls() {
        auto records            = liveFixture();
        records.primaryTimeline = timelineFixture();
        QVERIFY(load(records));
        m_model->setStepGoal(4000);
        m_window->resize(432, 960);
        QTRY_COMPARE(m_health->property("width").toInt(), 432);
        auto font = m_window->property("font").value<QFont>();
        font.setPixelSize(20);
        QVERIFY(m_window->setProperty("font", font));
        for (const auto &route : {"Dashboard", "Sleep", "Move", "Vitals", "Trends"}) {
            QVERIFY(page(route));
            verifyPresentation(route, true);
            const auto prefix = QString::fromLatin1(route) == "Trends" ?
                QStringLiteral("history") :
                QString::fromLatin1(route).toLower();
            for (const auto &suffix : {"GraphMode", "TextMode"}) {
                auto button = item(qPrintable(prefix + suffix));
                QVERIFY(button);
                auto content =
                    qobject_cast<QQuickItem *>(button->property("contentItem").value<QObject *>());
                QVERIFY(content);
                QTRY_VERIFY(content->implicitHeight() <= button->height());
            }
        }
    }

    void stagedLiveSourcesControls() {
        auto      *app      = QCoreApplication::instance();
        const auto previous = app->property("sablehealthStagedLive");
        app->setProperty("sablehealthStagedLive", true);
        const auto reset =
            qScopeGuard([app, previous] { app->setProperty("sablehealthStagedLive", previous); });
        QVERIFY(load());
        QVERIFY(m_model->stagedLive() && !m_model->readEnabled());
        QVERIFY(!m_health->property("refreshAvailable").toBool());
        QVERIFY(page("Sources"));
        auto restore = item("connectGoogleButton");
        QVERIFY(restore);
        QTRY_VERIFY(restore->isVisible() && restore->isEnabled());
        QCOMPARE(restore->property("text").toString(), QStringLiteral("Restore saved account"));
        auto sync = item("syncNowButton");
        QVERIFY(sync);
        auto disconnect = item("disconnectButton");
        QVERIFY(disconnect);
        QVERIFY(!sync->isVisible() && !disconnect->isVisible());
        QVERIFY(!m_model->sessionActive() && !m_model->connected());
    }

    void qualificationPerformance() {
        useTestAccount = true;
        refreshCalls   = 0;
        QElapsedTimer timer;
        timer.start();
        QVERIFY(load());
        QTRY_VERIFY(m_window->isActive());
        const auto     engineMs = timer.elapsed();
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write(R"({"installed":{"client_id":"synthetic.apps.googleusercontent.com"}})");
        client.flush();
        m_model->connectGoogle(QUrl::fromLocalFile(client.fileName()));
        QTRY_VERIFY(m_model->connected() && !m_model->busy() && m_model->sessionActive());
        QCOMPARE(refreshCalls.load(), 1);
        timer.restart();
        for (int i = 0; i < 10; ++i) {
            for (const auto &name : {"Dashboard", "Sleep", "Move", "Vitals", "Sources"}) {
                QVERIFY(page(name));
                QCoreApplication::processEvents();
            }
        }
        const auto navigationMs = timer.elapsed();
        QCOMPARE(refreshCalls.load(), 1);
        QVERIFY(page("Dashboard"));
        timer.restart();
        QVERIFY(QMetaObject::invokeMethod(m_health, "refreshView"));
        QTRY_VERIFY(!m_model->busy());
        const auto refreshMs = timer.elapsed();
        QCOMPARE(refreshCalls.load(), 2);
        QFile status("/proc/self/status");
        QVERIFY(status.open(QIODevice::ReadOnly));
        qint64 peakKiB = 0;
        for (const auto &line : status.readAll().split('\n')) {
            if (!line.startsWith("VmHWM:"))
                continue;
            const auto fields = line.simplified().split(' ');
            if (fields.size() == 3 && fields[2] == "kB")
                peakKiB = fields[1].toLongLong();
        }
        qInfo().noquote() << QStringLiteral("SH_N5_PERF engine_ms=%1 navigation50_ms=%2 "
                                            "synthetic_refresh_ms=%3 peak_kib=%4 reads=2")
                                 .arg(engineMs)
                                 .arg(navigationMs)
                                 .arg(refreshMs)
                                 .arg(peakKiB);
        // Conservative qualification limits, not published real-network latency targets.
        QVERIFY(engineMs <= 10000 && navigationMs <= 15000 && refreshMs <= 5000);
        QVERIFY(peakKiB > 0 && peakKiB <= 768 * 1024);
    }

    // The same UI binary can route through every screen on the physical compositor.
    // No real account, keyring, health records or system-level screenshots are used.
    void deviceVisualRoutes() {
        if (qEnvironmentVariableIsSet("SABLEHEALTH_PHYSICAL_ROUTE")) {
            QVERIFY(physicalVisualRoute());
            QVERIFY(!qEnvironmentVariable("SABLEHEALTH_UI_EVIDENCE").isEmpty());
        }
        auto records            = liveFixture();
        records.primaryTimeline = timelineFixture();
        records.sleepRecords    = {
            {"Synthetic primary", "23:00 – 04:00", 240, true, records.primaryTimeline}};
        QVERIFY(load(records));
        m_model->setStepGoal(4000);
        if (physicalVisualRoute())
            QTRY_VERIFY_WITH_TIMEOUT(m_window->isExposed(), 10000);
        for (const auto &theme : {"Light", "Dark"}) {
            m_model->setAppearance(theme);
            for (const auto &name : {"Dashboard", "Sleep", "Move", "Vitals", "Trends", "History",
                                     "Sources", "Settings", "Help", "Methods"}) {
                QVERIFY(page(name));
                QTRY_COMPARE(m_health->property("page").toString(), QString::fromLatin1(name));
                if (QString::fromLatin1(name) == QStringLiteral("History")) {
                    auto coverage = item("historyAnalyticsCoverage");
                    QVERIFY(coverage);
                    QTRY_VERIFY(coverage->property("text").toString().contains("6/7 observed"));
                    auto values = item("historyAnalyticsValues");
                    QVERIFY(values);
                    QTRY_VERIFY(values->property("text").toString().contains("Mean 208"));
                }
                verifyPresentation(QString::fromLatin1(name), false);
                QVERIFY(snapshot(QString("route-") + theme + '-' + name));
                if (item("presentationToolbar")->isVisible()) {
                    const auto route  = QString::fromLatin1(name);
                    const auto prefix = route == "Trends" || route == "History" ?
                        QStringLiteral("history") :
                        route.toLower();
                    auto       text   = item(qPrintable(prefix + "TextMode"));
                    QVERIFY(text);
                    QVERIFY(QMetaObject::invokeMethod(text, "clicked"));
                    QTRY_VERIFY(text->property("selected").toBool());
                    QVERIFY(snapshot(QString("route-") + theme + '-' + name + "-Text"));
                    auto graph = item(qPrintable(prefix + "GraphMode"));
                    QVERIFY(graph);
                    QVERIFY(QMetaObject::invokeMethod(graph, "clicked"));
                    QTRY_VERIFY(graph->property("selected").toBool());
                }
                if (QString::fromLatin1(name) == QStringLiteral("History")) {
                    QVERIFY(revealEvidenceItem(item("historyAnalytics")));
                    QVERIFY(snapshot(QString("route-") + theme + "-History-Analytics"));
                }
                if (QString::fromLatin1(name) == QStringLiteral("Sleep")) {
                    auto analysis = item("sleepAnalytics");
                    QVERIFY(analysis);
                    QTRY_VERIFY(analysis->property("text").toString().contains("83.3%"));
                    QTRY_VERIFY(analysis->property("text").toString().contains("withheld"));
                    QVERIFY(revealEvidenceItem(item("sleepTransitionGraph")));
                    QVERIFY(snapshot(QString("route-") + theme + "-Sleep-Timeline"));
                    QVERIFY(revealEvidenceItem(analysis));
                    QVERIFY(snapshot(QString("route-") + theme + "-Sleep-Analytics"));
                    QVERIFY(revealEvidenceItem(item("sleepPeriod0")));
                    QVERIFY(snapshot(QString("route-") + theme + "-Sleep-Periods"));
                }
            }
        }
    }

    void syntheticProviderGraphScaleAndAttribution() {
        GoogleHealth::Summary summary{QDate(2026, 12, 25),
                                      {{0, {GoogleHealth::Status::Available, 20000}}}};
        summary.history.insert(0, {10000, 13000, 12000, 20000, 24000, 18000, 16000});
        summary.history.insert(1, {80, 84, 83, 90, 88, 81, 85});
        QVERIFY(load(summary));
        QTRY_VERIFY(m_window->isActive());
        for (const auto name : {"stepsHistory", "restingHistory"}) {
            QVERIFY(page(QString::fromLatin1(name) == "stepsHistory" ? "Move" : "Vitals"));
            auto chart = item(name);
            QVERIFY(chart);
            QTRY_COMPARE(samples(chart).size(), 7);
            const double low  = chart->property("lowerBound").toDouble();
            const double high = chart->property("upperBound").toDouble();
            QVERIFY(high > low);
            for (const auto &value : samples(chart))
                QVERIFY(value.toDouble() >= low && value.toDouble() <= high);
            auto label = chart->findChild<QObject *>("historyValues");
            QVERIFY(label && label->property("text").toString().startsWith("Google Health"));
            auto plot = chart->findChild<QQuickItem *>("historyPlot");
            QVERIFY(plot);
            auto grab = plot->grabToImage();
            QVERIFY(grab);
            QTRY_VERIFY(!grab->image().isNull());
        }
        QVERIFY(snapshot("synthetic-provider-trends"));
    }
};

int main(int argc, char **argv) {
    QTemporaryDir config;
    if (!config.isValid())
        return 2;
    qputenv("HOME", config.path().toUtf8());
    qputenv("XDG_CONFIG_HOME", config.path().toUtf8());
    qputenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent-sablehealth-test-bus");
    QStandardPaths::setTestModeEnabled(true);
    QGuiApplication app(argc, argv);
    QQuickStyle::setStyle(QStringLiteral("Basic"));
    qmlRegisterSingletonType<HealthModel>(
        "Sable.Health", 1, 0, "HealthModel", [](QQmlEngine *engine, QJSEngine *) -> QObject * {
            if (!useTestAccount)
                return new HealthModel(engine);
            auto *network = new NativeTest::Manager;
            auto *account = new NativeTest::TestAccount(network, [](const QUrl &url) {
                NativeTest::callback(url, "code=synthetic");
                return true;
            });
            network->setParent(account);
            auto *model = new HealthModel(
                account,
                [](QDate date, const QByteArray &, const std::shared_ptr<std::atomic_bool> &) {
                    const int attempt = ++refreshCalls;
                    QThread::msleep(80);
                    auto summary = liveFixture();
                    summary.date = date;
                    if (changingSnapshots.load()) {
                        const int value    = (date == QDate::currentDate() ? 1000 : 2000) + attempt;
                        summary.metrics[0] = {GoogleHealth::Status::Available, value};
                        summary.metrics[1] = {GoogleHealth::Status::Available, 60 + attempt};
                        summary.history[0][0]   = value;
                        summary.history[1][0]   = 60 + attempt;
                        summary.primaryTimeline = timelineFixture();
                        summary.sleepRecords    = {{"Synthetic primary", "23:00 – 04:00", 240, true,
                                                    summary.primaryTimeline}};
                        summary.sourceState     = GoogleHealth::SourceState::Complete;
                        summary.sourceCategories = summary.sourceExpected = 8;
                    }
                    return summary;
                },
                engine);
            account->setParent(model);
            return model;
        });
    UiTest test;
    return QTest::qExec(&test, argc, argv);
}

#include "ui_test.moc"
