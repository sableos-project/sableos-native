// SPDX-License-Identifier: Apache-2.0
#include "GoogleHealth.h"
#include "GoogleSources.h"
#include "GoogleHistory.h"
#include "GoogleTransport.h"
#include <QTcpServer>
#include <QTcpSocket>
#include "Core.h"
#include <QUrlQuery>
#include <QJsonArray>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkProxy>
#include <QTimer>
#include <QElapsedTimer>
#include <QtTest>
#include <cstring>

using namespace GoogleHealth;
namespace {
    const QDate Day(2026, 12, 25);

    QJsonObject civil(QDate date) {
        return {{"date",
                 QJsonObject{{"year", date.year()}, {"month", date.month()}, {"day", date.day()}}},
                {"time", QJsonObject{}}};
    }

    QByteArray encode(const QJsonObject &object) {
        return QJsonDocument(object).toJson(QJsonDocument::Compact);
    }

    QJsonObject bucket(const QString &group, const QString &field, const QJsonValue &value) {
        return {{"civilStartTime", civil(Day)},
                {"civilEndTime", civil(Day.addDays(1))},
                {group, QJsonObject{{field, value}}}};
    }

    Response rollup(const QJsonArray &rows) {
        return {200, encode({{"rollupDataPoints", rows}})};
    }

    QJsonObject sleepRow(bool main, QDate day, QString minutes) {
        return {{"sleep",
                 QJsonObject{{"interval", QJsonObject{{"civilEndTime", civil(day)}}},
                             {"metadata", QJsonObject{{"mainSleep", main}}},
                             {"summary", QJsonObject{{"minutesAsleep", minutes}}}}}};
    }

    Response sleepRows(const QJsonArray &rows) {
        return {200, encode({{"dataPoints", rows}})};
    }

    QJsonObject originDaily(int id, const QString &name, const QString &platform) {
        const auto type  = QString::fromUtf8(sh_provider_field(id, 0));
        const auto field = QString::fromUtf8(sh_provider_field(id, 1));
        return {{"name", "users/me/dataTypes/" + type + "/dataPoints/" + name},
                {"dataSource", QJsonObject{{"platform", platform}}},
                {field, QJsonObject{{"date", civil(Day).value("date")}, {"beatsPerMinute", "63"}}}};
    }

    QJsonObject originSleep(const QString &name, const QString &platform, const QString &device,
                            int minutes) {
        auto row      = originDaily(2, name, platform);
        auto start    = civil(Day.addDays(-1));
        start["time"] = QJsonObject{{"hours", 23}};
        auto end      = civil(Day);
        end["time"]   = QJsonObject{{"hours", 7}};
        row["sleep"] =
            QJsonObject{{"interval", QJsonObject{{"civilStartTime", start}, {"civilEndTime", end}}},
                        {"metadata", QJsonObject{{"mainSleep", true}}},
                        {"summary", QJsonObject{{"minutesAsleep", QString::number(minutes)}}}};
        row["dataSource"] =
            QJsonObject{{"platform", platform}, {"device", QJsonObject{{"displayName", device}}}};
        return row;
    }

    Summary origins(const QMap<int, QJsonArray> &rows, const Sources::Context &context = {}) {
        Summary result{Day, {{2, {Status::Available, 420}}}};
        Sources::read(result, context, [&](const Request &plan) {
            for (auto it = rows.cbegin(); it != rows.cend(); ++it)
                if (plan.url.path().contains(
                        '/' + QString::fromUtf8(sh_provider_field(it.key(), 0)) + '/'))
                    return sleepRows(it.value());
            return sleepRows({});
        });
        return result;
    }

    class FakeReply : public QNetworkReply {
      public:
        FakeReply(const QNetworkRequest &request, QByteArray payload, int status, QObject *parent,
                  int delay = 0, bool transportError = false, bool closedFinish = false,
                  bool closeBeforeReady = false)
            : QNetworkReply(parent)
            , data(std::move(payload)) {
            setRequest(request);
            setUrl(request.url());
            setAttribute(QNetworkRequest::HttpStatusCodeAttribute, status);
            open(QIODevice::ReadOnly | QIODevice::Unbuffered);
            if (status == 403)
                setError(QNetworkReply::ContentAccessDenied, QStringLiteral("synthetic"));
            else if (transportError)
                setError(QNetworkReply::ConnectionRefusedError, QStringLiteral("synthetic"));
            QTimer::singleShot(delay, this, [this, closedFinish, closeBeforeReady] {
                if (isFinished())
                    return;
                if (closedFinish && closeBeforeReady)
                    QIODevice::close();
                emit readyRead();
                if (!isFinished()) {
                    if (closedFinish)
                        QIODevice::close();
                    setFinished(true);
                    emit finished();
                }
            });
        }
        void abort() override {
            if (isFinished())
                return;
            QIODevice::close();
            setError(QNetworkReply::OperationCanceledError, QStringLiteral("synthetic"));
            setFinished(true);
            emit finished();
        }
        qint64 bytesAvailable() const override {
            return data.size() + QNetworkReply::bytesAvailable();
        }

      protected:
        qint64 readData(char *destination, qint64 maximum) override {
            const auto count = qMin(maximum, qint64(data.size()));
            if (!count)
                return -1;
            std::memcpy(destination, data.constData(), size_t(count));
            data.remove(0, count);
            return count;
        }

      private:
        QByteArray data;
    };

    class FakeManager : public QNetworkAccessManager {
      public:
        int        calls            = 0;
        int        status           = 200;
        int        denyAt           = 0;
        int        delay            = 0;
        int        active           = 0;
        int        peak             = 0;
        bool       transportError   = false;
        bool       closedFinish     = false;
        bool       closeBeforeReady = false;
        QByteArray payload          = "{}";
        std::function<Response(const QNetworkRequest &, const QByteArray &)> handler;

      protected:
        QNetworkReply *createRequest(Operation operation, const QNetworkRequest &request,
                                     QIODevice *outgoing) override {
            ++calls;
            Q_ASSERT(request.url().scheme() == "https");
            Q_ASSERT(request.url().host() == "health.googleapis.com");
            Q_ASSERT(request.rawHeader("Authorization") == "Bearer synthetic.token");
            Q_ASSERT(request.attribute(QNetworkRequest::RedirectPolicyAttribute).toInt() ==
                     QNetworkRequest::ManualRedirectPolicy);
            Q_ASSERT(!request.attribute(QNetworkRequest::Http2AllowedAttribute).toBool());
            Q_ASSERT(operation == (outgoing ? PostOperation : GetOperation));
            const auto response = handler ?
                handler(request, outgoing ? outgoing->readAll() : QByteArray{}) :
                Response{calls == denyAt ? 401 : status, payload};
            auto      *reply = new FakeReply(request, response.body, response.status, this, delay,
                                             transportError, closedFinish, closeBeforeReady);
            ++active;
            peak = qMax(peak, active);
            connect(reply, &QNetworkReply::finished, this, [this] { --active; });
            return reply;
        }
    };
}

class GoogleHealthTest : public QObject {
    Q_OBJECT
  private slots:
    void sleepChronologyValidation() {
        const auto interval = QJsonObject{{"startTime", "2026-11-01T04:00:00Z"},
                                          {"endTime", "2026-11-01T11:00:00Z"},
                                          {"startUtcOffset", "-14400s"},
                                          {"endUtcOffset", "-18000s"}};
        const auto period   = [](QString start, QString end, QString kind,
                                 QString offset = "-18000s") {
            return QJsonObject{{"startTime", start},
                               {"endTime", end},
                               {"startUtcOffset", offset},
                               {"endUtcOffset", offset},
                               {"type", kind}};
        };
        const auto awake = period("2026-11-01T07:00:00Z", "2026-11-01T07:15:00Z", "AWAKE");
        const auto deep = period("2026-11-01T04:00:00Z", "2026-11-01T06:00:00Z", "DEEP", "-14400s");
        const auto rem  = period("2026-11-01T08:00:00Z", "2026-11-01T11:00:00Z", "REM");
        QJsonObject sleep{{"interval", interval}, {"stages", QJsonArray{rem, awake, deep}}};
        const auto  parsed = parseSleepTimeline(sleep);
        QCOMPARE(parsed.duration, 7 * 3600000LL);
        QCOMPARE(parsed.start, QStringLiteral("2026-11-01 00:00:00"));
        QCOMPARE(parsed.end, QStringLiteral("2026-11-01 06:00:00"));
        QCOMPARE(parsed.periods.size(), 3);
        QCOMPARE(parsed.periods[0].type, QStringLiteral("DEEP"));
        QCOMPARE(parsed.periods[1].offset, 3 * 3600000LL);
        QCOMPARE(parsed.periods[1].duration, 15 * 60000LL);
        // Missing ranges are not filled; overlaps and out-of-session stages fail closed.
        for (const auto &invalid :
             QJsonArray{QJsonArray{deep, deep},
                        QJsonArray{period("2026-11-01T03:00:00Z", "2026-11-01T05:00:00Z", "LIGHT")},
                        QJsonArray{period("2026-11-01T10:00:00Z", "2026-11-01T12:00:00Z", "LIGHT")},
                        QJsonArray{period("2026-11-01T07:00:00", "2026-11-01T08:00:00Z", "LIGHT")},
                        QJsonArray{period("2026-11-01T07:00:00Z", "2026-11-01T07:00:00Z", "LIGHT")},
                        false, QJsonArray{}}) {
            sleep["stages"] = invalid;
            QVERIFY(parseSleepTimeline(sleep).periods.isEmpty());
        }
        sleep["stages"] =
            QJsonArray{period("2026-11-01T07:00:00Z", "2026-11-01T08:00:00Z", "FUTURE_STAGE")};
        QCOMPARE(parseSleepTimeline(sleep).periods.first().type, QStringLiteral("UNKNOWN"));
        sleep["stages"]   = QJsonArray{awake, rem};
        sleep["summary"]  = QJsonObject{{"minutesAsleep", "360"}};
        sleep["metadata"] = QJsonObject{{"mainSleep", true}};
        const auto result = read(QDate(2026, 11, 1), [&](const Request &plan) {
            return plan.url.path().contains("/sleep/") ?
                sleepRows({QJsonObject{{"sleep", sleep}}}) :
                Response{200, "{}"};
        });
        QCOMPARE(result.primaryTimeline.periods.size(), 2);
        sleep.remove("stages");
        QVERIFY(parseSleepTimeline(sleep).periods.isEmpty());
        // Raw individual records need their own chronology and must not alter primary totals.
        auto raw             = originSleep("raw-timeline", "FITBIT", "", 420);
        auto rawSleep        = raw.value("sleep").toObject();
        rawSleep["interval"] = QJsonObject{{"startTime", "2026-12-24T23:00:00Z"},
                                           {"endTime", "2026-12-25T07:00:00Z"},
                                           {"startUtcOffset", "0s"},
                                           {"endUtcOffset", "0s"}};
        rawSleep["stages"] =
            QJsonArray{period("2026-12-25T01:00:00Z", "2026-12-25T02:00:00Z", "LIGHT", "0s")};
        raw["sleep"] = rawSleep;
        const auto sources =
            origins({{2, QJsonArray{raw, originSleep("other", "HEALTH_KIT", "", 380)}}});
        QCOMPARE(sources.sleepRecords.size(), 2);
        QVERIFY(sources.primaryTimeline.periods.isEmpty());
        for (const auto &record : sources.sleepRecords) {
            QCOMPARE(record.timeline.periods.size(), record.origin.contains("Fitbit") ? 1 : 0);
        }
    }

    void chronologyRejectsInvalidProviderIntervalsAndExcessStages() {
        const QJsonObject interval{{"startTime", "2026-12-24T23:00:00Z"},
                                   {"endTime", "2026-12-25T07:00:00Z"},
                                   {"startUtcOffset", "0s"},
                                   {"endUtcOffset", "0s"}};
        auto              stage = interval;
        stage["type"]           = "ASLEEP";
        const auto timeline     = [&](const QJsonObject &span, const QJsonArray &periods) {
            return parseSleepTimeline({{"interval", span}, {"stages", periods}});
        };
        QCOMPARE(timeline(interval, {stage}).periods.first().type, QStringLiteral("ASLEEP"));
        stage["type"] = "RESTLESS";
        QCOMPARE(timeline(interval, {stage}).periods.first().type, QStringLiteral("RESTLESS"));
        for (const auto &change :
             QList<QPair<QString, QJsonValue>>{{"endTime", "invalidZ"},
                                               {"endUtcOffset", "99999s"},
                                               {"startUtcOffset", ""},
                                               {"startTime", "2026-12-25T07:00:00Z"},
                                               {"endTime", "2026-12-28T07:00:00Z"}}) {
            auto invalid          = interval;
            invalid[change.first] = change.second;
            QCOMPARE(timeline(invalid, {stage}).duration, qint64(0));
        }
        for (const auto &change : QList<QPair<QString, QJsonValue>>{{"endTime", "invalidZ"},
                                                                    {"startUtcOffset", "99999s"},
                                                                    {"endUtcOffset", "99999s"},
                                                                    {"type", ""},
                                                                    {"type", false}}) {
            auto invalid          = stage;
            invalid[change.first] = change.second;
            QVERIFY(timeline(interval, {invalid}).periods.isEmpty());
        }
        QJsonArray excess;
        for (int i = 0; i < 2049; ++i)
            excess.append(stage);
        QVERIFY(timeline(interval, excess).periods.isEmpty());
        QVERIFY(timeline(interval, {42}).periods.isEmpty());

        const auto date = civil(Day).value("date");
        QCOMPARE(providerRecordDate(date), Day);
        for (const auto &invalid :
             QJsonArray{QJsonObject{{"year", -1}, {"month", 12}, {"day", 25}},
                        QJsonObject{{"year", 10000}, {"month", 12}, {"day", 25}},
                        QJsonObject{{"year", 2026}, {"month", 12}, {"day", 25}, {"extra", 1}}})
            QVERIFY(!providerRecordDate(invalid).isValid());
        auto wall = civil(Day);
        wall.remove("time");
        const auto civilMidnight = providerSessionTime({{"civilStartTime", wall}}, "start");
        QCOMPARE(civilMidnight.date(), Day);
        QCOMPARE(civilMidnight.time(), QTime(0, 0));
        QCOMPARE(civilMidnight.offsetFromUtc(), 0);
        const auto shifted = providerSessionTime(
            {{"startTime", "2026-12-25T03:10:00Z"}, {"startUtcOffset", "-18000s"}}, "start");
        QCOMPARE(shifted.date(), QDate(2026, 12, 24));
        QCOMPARE(shifted.time(), QTime(22, 10));
        QCOMPARE(shifted.offsetFromUtc(), 0);
        wall["time"] = QJsonObject{{"hours", "1"}};
        QVERIFY(!providerSessionTime({{"civilStartTime", wall}}, "start").isValid());
    }

    void pageValidationAndRollupCheckpoints() {
        const auto plan      = request(0, Day);
        const auto one       = bucket("steps", "countSum", "1");
        int        calls     = 0;
        const auto collected = collectPages(
            plan,
            [&](const Request &request) {
                const auto body = QJsonDocument::fromJson(request.body).object();
                ++calls;
                if (calls == 1 && !body.contains("pageToken"))
                    return Response{
                        200,
                        encode({{"rollupDataPoints", QJsonArray{}}, {"nextPageToken", "second"}})};
                if (calls == 2 && body.value("pageToken") == "second")
                    return rollup({one});
                return Response{400, {}};
            },
            "rollupDataPoints");
        QCOMPARE(calls, 2);
        QCOMPARE(parse(0, Day, collected).value, qint64(1));
        for (const auto &value : QJsonArray{false, 42, QString(2049, 'x')}) {
            const auto failed = collectPages(
                plan,
                [&](const Request &) { return Response{200, encode({{"nextPageToken", value}})}; },
                "rollupDataPoints");
            QCOMPARE(failed.check, Check::PageToken);
            QCOMPARE(failed.issue, Issue::Incomplete);
            QVERIFY(failed.body.isEmpty());
        }
        calls               = 0;
        const auto combined = collectPages(
            plan,
            [&](const Request &) {
                // Each page fits the limit, whereas the accumulated payload does not.
                ++calls;
                return Response{200,
                                encode({{"rollupDataPoints", QJsonArray{QString(300000, 'x')}},
                                        {"nextPageToken", QString::number(calls)}})};
            },
            "rollupDataPoints");
        QCOMPARE(calls, 2);
        QCOMPARE(combined.check, Check::PageLimit);
        QVERIFY(combined.body.isEmpty());

        auto malformed              = one;
        auto start                  = civil(Day);
        start["time"]               = false;
        malformed["civilStartTime"] = start;
        QCOMPARE(parse(0, Day, rollup({malformed})).check, Check::WindowBoundary);
        start["time"]               = QJsonObject{{"hours", "0"}};
        malformed["civilStartTime"] = start;
        QCOMPARE(parse(0, Day, rollup({malformed})).check, Check::WindowBoundary);
        const auto level = [](const QString &type, const QJsonValue &minutes) {
            return QJsonObject{{"activityLevel", type}, {"activeMinutesSum", minutes}};
        };
        const auto active = [&](const QJsonValue &levels) {
            return parse(
                6, Day,
                rollup({bucket("activeMinutes", "activeMinutesRollupByActivityLevel", levels)}));
        };
        auto absent = bucket("activeMinutes", "activeMinutesRollupByActivityLevel", QJsonArray{});
        absent["activeMinutes"] = QJsonObject{};
        QCOMPARE(parse(6, Day, rollup({absent})).status, Status::Missing);
        for (const auto &bad :
             QJsonArray{true, QJsonArray{level("MODERATE", "bad")},
                        QJsonArray{level("MODERATE", "5"), level("MODERATE", "6")},
                        QJsonArray{level("UNKNOWN", "1")}})
            QCOMPARE(active(bad).check, Check::ActivityLevels);
        QCOMPARE(active(QJsonArray{level("VIGOROUS", "15")}).value, qint64(15));
        QCOMPARE(checkText(Check::WindowCount), QStringLiteral("window-count"));
        QCOMPARE(checkText(Check::WindowBoundary), QStringLiteral("window-boundary"));
        QCOMPARE(checkText(Check::ActivityLevels), QStringLiteral("activity-levels"));
        QCOMPARE(checkText(Check::PageLimit), QStringLiteral("page-limit"));
        QCOMPARE(checkText(Check::BodyLimit), QStringLiteral("body-limit"));
        QCOMPARE(checkText(Check::NumericValue), QStringLiteral("numeric-value"));
    }

    void init() {
        QTest::failOnWarning(QRegularExpression("QIODevice::read.*device not open"));
    }

    void realHttpReplyAbortIsQuiet_data() {
        QTest::addColumn<int>("scenario");
        QTest::newRow("deadline") << 0;
        QTest::newRow("cancellation") << 1;
        QTest::newRow("oversized-stream") << 2;
    }

    void realHttpReplyAbortIsQuiet() {
        QFETCH(int, scenario);
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        connect(&server, &QTcpServer::newConnection, this, [&] {
            while (server.hasPendingConnections()) {
                auto *socket = server.nextPendingConnection();
                connect(socket, &QTcpSocket::disconnected, socket, &QObject::deleteLater);
                if (scenario == 2) {
                    const QByteArray body(512 * 1024 + 1, 'x');
                    socket->write(
                        "HTTP/1.1 200 OK\r\nContent-Length: " + QByteArray::number(body.size()) +
                        "\r\nConnection: close\r\n\r\n" + body);
                }
            }
        });
        QNetworkAccessManager manager;
        manager.setProxy(QNetworkProxy::NoProxy);
        QElapsedTimer clock;
        clock.start();
        Transport  transport(manager, "synthetic.local.token",
                             [&] { return scenario == 1 && clock.elapsed() >= 5; },
                             {scenario == 0 ? 20 : 1000, 2000});
        const auto result = transport.fetch(
            {QUrl(QStringLiteral("http://127.0.0.1:%1/synthetic").arg(server.serverPort())), {}});
        const auto expected = scenario == 0 ? Issue::Timeout :
            scenario == 1                   ? Issue::Cancelled :
                                              Issue::InvalidResponse;
        QCOMPARE(result.issue, expected);
        QVERIFY(result.body.isEmpty());
        QVERIFY(clock.elapsed() < 1800);
    }

    void closedSuccessfulReplyIsHeldWithoutWarning() {
        for (bool before : {false, true}) {
            FakeManager manager;
            manager.closedFinish     = true;
            manager.closeBeforeReady = before;
            manager.payload          = "{\"dataPoints\":[]}";
            const auto result        = fetchSession(Day, "synthetic.token", manager);
            QCOMPARE(result.metrics.value(0).status, Status::Held);
            QCOMPARE(result.metrics.value(0).issue, Issue::Network);
            QVERIFY(manager.peak <= 3 && manager.active == 0);
        }
    }

    void historySharesTransportCacheAndBoundedConcurrency() {
        FakeManager cached;
        cached.handler = [](const QNetworkRequest &request, const QByteArray &body) {
            return body.isEmpty() ? sleepRows({}) : rollup({});
        };
        const auto seven = fetchSession(Day, "synthetic.token", cached, {}, {}, {0, 7, true});
        QCOMPARE(cached.calls, 23);
        QCOMPARE(seven.range.points.size(), 7);
        QVERIFY(seven.range.issue == Issue::None);
        QVERIFY(cached.peak <= 3);
        FakeManager longRange;
        longRange.handler = cached.handler;
        const auto ninety = fetchSession(Day, "synthetic.token", longRange, {}, {}, {1, 90, true});
        QCOMPARE(longRange.calls, 30);
        QCOMPARE(ninety.range.points.size(), 90);
        QVERIFY(ninety.range.issue == Issue::None);
        QVERIFY(longRange.peak <= 3);
        FakeManager invalid;
        fetchSession(Day, "synthetic.token", invalid, {}, {}, {3, 90, true});
        QCOMPARE(invalid.calls, 0);
    }

    void historyFailurePreservesGoodDailyDataAndDenialClearsAll() {
        for (const int status : {500, 401, 403}) {
            FakeManager manager;
            manager.handler = [status](const QNetworkRequest &, const QByteArray &body) {
                if (body.isEmpty())
                    return sleepRows({});
                const auto obj   = QJsonDocument::fromJson(body).object();
                const auto start = obj.value("range")
                                       .toObject()
                                       .value("start")
                                       .toObject()
                                       .value("date")
                                       .toObject();
                const auto end =
                    obj.value("range").toObject().value("end").toObject().value("date").toObject();
                if (start != civil(Day).value("date").toObject() &&
                    end != civil(Day.addDays(1)).value("date").toObject())
                    return Response{status, "{}"};
                return rollup({bucket("steps", "countSum", "1234")});
            };
            const auto summary =
                fetchSession(Day, "synthetic.token", manager, {}, {}, {1, 90, true});
            if (status == 500) {
                QVERIFY(summary.metrics.value(0).status == Status::Available);
                QVERIFY(summary.range.issue == Issue::Http);
                QVERIFY(summary.range.points.isEmpty());
            } else {
                QVERIFY(summary.metrics.value(0).status == Status::Denied);
                QVERIFY(summary.range.points.isEmpty() && summary.history.isEmpty());
                QVERIFY(summary.origins.isEmpty() && summary.stageTotals.isEmpty());
            }
        }
    }

    void phaseBudgetLeavesTimeForLaterReadsAndRetainsAbsoluteCeiling() {
        FakeManager manager;
        manager.delay = 80;
        Transport  transport(manager, "synthetic.token", {}, {100, 400});
        const auto daily  = request(0, Day);
        const auto origin = request(2, Day);
        transport.beginPhase(15);
        transport.preload({daily});
        QCOMPARE(transport.fetch(daily).issue, Issue::TimeLimit);
        QCOMPARE(manager.active, 0);
        QCOMPARE(manager.calls, 1);
        manager.delay = 0;
        transport.beginPhase(200);
        transport.preload({origin});
        QCOMPARE(transport.fetch(origin).status, 200);
        QCOMPARE(transport.fetch(daily).status, 200);
        QCOMPARE(manager.calls, 3);
        QCOMPARE(manager.active, 0);
        QVERIFY(manager.peak <= 3);

        FakeManager slow;
        slow.delay = 200;
        Transport capped(slow, "synthetic.token", {}, {100, 20});
        capped.beginPhase(1000);
        QCOMPARE(capped.fetch(daily).issue, Issue::TimeLimit);
        const int attempts = slow.calls;
        QTest::qWait(25); // Allow the absolute ceiling to expire even on a coarse timer.
        capped.beginPhase(1000);
        QCOMPARE(capped.fetch(origin).issue, Issue::TimeLimit);
        QCOMPARE(slow.calls, attempts);
    }

    void dailySnapshotPrecedesOriginReadsAndLateDenialStillClears() {
        for (const int denyAt : {0, 16}) {
            FakeManager manager;
            manager.denyAt       = denyAt;
            int        published = 0;
            const auto result    = fetchSession(
                Day, "synthetic.token", manager, {}, {}, {}, [&](const Summary &snapshot) {
                    ++published;
                    QVERIFY(snapshot.provisional);
                    QCOMPARE(snapshot.date, Day);
                    QCOMPARE(snapshot.sourceState, SourceState::NotRead);
                    QCOMPARE(snapshot.sourceExpected, 8);
                    QCOMPARE(manager.calls, 15);
                    QCOMPARE(snapshot.metrics.size(), 13);
                });
            QCOMPARE(published, 1);
            QVERIFY(!result.provisional);
            if (denyAt) {
                QCOMPARE(result.metrics.value(0).status, Status::Denied);
                QCOMPARE(result.metrics.value(0).httpStatus, 401);
                QVERIFY(result.history.isEmpty() && result.origins.isEmpty());
            } else {
                QCOMPARE(result.sourceState, SourceState::Complete);
                QCOMPARE(result.sourceCategories, 8);
                QCOMPARE(manager.calls, 23);
            }
            QVERIFY(manager.peak <= 3 && manager.active == 0);
        }
    }

    void historyUsesSameCancellationAndTotalDeadline() {
        FakeManager manager;
        manager.delay   = 10;
        manager.handler = [](const QNetworkRequest &, const QByteArray &body) {
            return body.isEmpty() ? sleepRows({}) : rollup({});
        };
        const auto summary =
            fetchSession(Day, "synthetic.token", manager, {}, {100, 30}, {1, 90, true});
        QVERIFY(summary.elapsedMs < 500);
        QVERIFY(summary.range.issue == Issue::TimeLimit || summary.range.issue == Issue::Timeout);
        FakeManager cancelled;
        const auto  stopped =
            fetchSession(Day, "synthetic.token", cancelled, [] { return true; }, {}, {1, 90, true});
        QCOMPARE(cancelled.calls, 0);
        QVERIFY(stopped.range.issue == Issue::Cancelled);
    }

    void historyWindowEndIndependentOfDailyDate() {
        FakeManager manager;
        const auto  end        = Day.addDays(-12);
        const auto  start      = end.addDays(-6);
        int         rangeCalls = 0;
        manager.handler        = [&](const QNetworkRequest &request, const QByteArray &body) {
            const auto bounds = QJsonDocument::fromJson(body).object().value("range").toObject();
            if (request.url().path().contains("/steps/") && bounds.value("start") == civil(start)) {
                ++rangeCalls;
                auto row              = bucket("steps", "countSum", "42");
                row["civilStartTime"] = civil(end);
                row["civilEndTime"]   = civil(end.addDays(1));
                return rollup({row});
            }
            return body.isEmpty() ? sleepRows({}) : rollup({});
        };
        const auto result =
            fetchSession(Day, "synthetic.token", manager, {}, {}, {0, 7, true}, {}, end);
        QCOMPARE(result.date, Day);
        QCOMPARE(result.range.end, end);
        QCOMPARE(result.range.points.size(), 7);
        QCOMPARE(result.range.points.first().day, start);
        QCOMPARE(result.range.points.last().day, end);
        QCOMPARE(result.range.points.last().metric.value, 42);
        QCOMPARE(rangeCalls, 1);
        QVERIFY(manager.peak <= 3);
    }

    void requestsAreReadOnly() {
        for (int id : {0, 1, 7}) {
            const auto plan = request(id, Day);
            QCOMPARE(plan.url.host(), QStringLiteral("health.googleapis.com"));
            QVERIFY(plan.url.path().endsWith("dataPoints:dailyRollUp"));
            QCOMPARE(
                QJsonDocument::fromJson(plan.body).object().value("dataSourceFamily").toString(),
                QStringLiteral("users/me/dataSourceFamilies/all-sources"));
        }
        const auto sleep = request(2, Day);
        QVERIFY(sleep.body.isEmpty());
        QVERIFY(sleep.url.path().endsWith("dataPoints:reconcile"));
        QVERIFY(sleep.url.query().contains("civil_end_time"));
        QVERIFY(request(99, Day).url.isEmpty());
        QVERIFY(request(0, {}).url.isEmpty());
    }

    void rollupsAndMissing() {
        const auto steps = bucket("steps", "countSum", "0");
        QCOMPARE(parse(0, Day, rollup({steps})).value, 0);
        QCOMPARE(parse(1, Day, rollup({bucket("heartRate", "beatsPerMinuteAvg", 74.2)})).value, 74);
        QCOMPARE(parse(7, Day, rollup({bucket("distance", "millimetersSum", "1609344")})).value,
                 100);
        auto noData = steps;
        noData.remove("steps");
        QCOMPARE(parse(0, Day, rollup({noData})).status, Status::Missing);
        QCOMPARE(parse(0, Day, rollup({})).status, Status::Missing);
        QCOMPARE(parse(0, Day, rollup({steps, steps})).status, Status::Held);
        auto wrongDay            = steps;
        wrongDay["civilEndTime"] = civil(Day);
        QCOMPARE(parse(0, Day, rollup({wrongDay})).status, Status::Held);
        auto wrongTime              = steps;
        auto start                  = civil(Day);
        start["time"]               = QJsonObject{{"hours", 1}};
        wrongTime["civilStartTime"] = start;
        QCOMPARE(parse(0, Day, rollup({wrongTime})).status, Status::Held);
        for (const auto value : {QJsonValue("invalid"), QJsonValue("-1"), QJsonValue(20)})
            QCOMPARE(parse(0, Day, rollup({bucket("steps", "countSum", value)})).status,
                     Status::Held);
        auto wrongGroup     = steps;
        wrongGroup["steps"] = "not-object";
        QCOMPARE(parse(0, Day, rollup({wrongGroup})).status, Status::Held);
    }

    void sleepAndIncompletePages() {
        const auto main = sleepRow(true, Day, "462");
        QCOMPARE(parse(2, Day, sleepRows({sleepRow(false, Day, "20"), main})).value, 462);
        QCOMPARE(parse(2, Day, sleepRows({sleepRow(false, Day, "20")})).status, Status::Missing);
        QCOMPARE(parse(2, Day, sleepRows({main, main})).status, Status::Held);
        QCOMPARE(parse(2, Day, sleepRows({sleepRow(true, Day.addDays(1), "10")})).status,
                 Status::Held);
        for (const QByteArray &body :
             {QByteArray("not-json"), QByteArray("{\"nextPageToken\":\"more\"}"),
              QByteArray("{\"nextPageToken\":1}"), QByteArray("{\"rollupDataPoints\":1}"),
              QByteArray(524289, 'x')})
            QCOMPARE(parse(0, Day, {200, body}).status, Status::Held);
        QCOMPARE(parse(0, Day, {401, {}}).status, Status::Denied);
        QCOMPARE(parse(0, Day, {403, {}}).status, Status::Denied);
        QCOMPARE(parse(0, Day, {429, {}}).status, Status::Held);
        QCOMPARE(parse(99, Day, {200, "{}"}).status, Status::Held);
        QCOMPARE(parse(0, {}, {200, "{}"}).status, Status::Held);
    }

    void dailyActivityAndPagination() {
        const auto date = civil(Day).value("date");
        for (const auto &item : QList<QPair<int, QJsonObject>>{
                 {4,
                  {{"dailyRestingHeartRate",
                    QJsonObject{{"date", date}, {"beatsPerMinute", "61"}}}}},
                 {5,
                  {{"dailyHeartRateVariability",
                    QJsonObject{{"date", date},
                                {"averageHeartRateVariabilityMilliseconds", 43.0}}}}},
                 {11,
                  {{"dailyRespiratoryRate",
                    QJsonObject{{"date", date}, {"breathsPerMinute", 17.0}}}}},
                 {12,
                  {{"dailyOxygenSaturation",
                    QJsonObject{{"date", date}, {"averagePercentage", 98.0}}}}}}) {
            QCOMPARE(
                parse(item.first, Day, {200, encode({{"dataPoints", QJsonArray{item.second}}})})
                    .status,
                Status::Available);
            QCOMPARE(parse(item.first, Day,
                           {200, encode({{"dataPoints", QJsonArray{item.second, item.second}}})})
                         .status,
                     Status::Held);
            QCOMPARE(parse(item.first, Day.addDays(1),
                           {200, encode({{"dataPoints", QJsonArray{item.second}}})})
                         .status,
                     Status::Held);
            QVERIFY(request(item.first, Day).url.path().endsWith("/dataPoints:reconcile"));
        }
        auto active = bucket(
            "activeMinutes", "activeMinutesRollupByActivityLevel",
            QJsonArray{QJsonObject{{"activityLevel", "LIGHT"}, {"activeMinutesSum", "10"}},
                       QJsonObject{{"activityLevel", "MODERATE"}, {"activeMinutesSum", "20"}}});
        QCOMPARE(parse(6, Day, rollup({active})).value, 20);
        QCOMPARE(parse(8, Day, rollup({bucket("totalCalories", "kcalSum", 512.4)})).value, 512);
        const auto exercise = QJsonObject{
            {"exercise", QJsonObject{{"interval", QJsonObject{{"civilStartTime", civil(Day)}}}}}};
        QCOMPARE(parse(9, Day, {200, encode({{"dataPoints", QJsonArray{exercise}}})}).value, 1);
        int        pages = 0;
        const auto paged = read(Day, [&](const Request &plan) {
            if (!plan.url.path().contains("/sleep/"))
                return Response{200, "{}"};
            ++pages;
            return pages == 1 ?
                Response{200,
                         encode({{"dataPoints", QJsonArray{sleepRow(false, Day, "20")}},
                                 {"nextPageToken", "second"}})} :
                sleepRows({sleepRow(true, Day, "462")});
        });
        QCOMPARE(pages, 2);
        QCOMPARE(paged.metrics.value(2).value, 462);
        const auto loop = read(
            Day, [](const Request &) { return Response{200, "{\"nextPageToken\":\"loop\"}"}; });
        QCOMPARE(loop.metrics.value(2).status, Status::Held);
    }

    void sourceSpecificMetricsAndCancellation() {
        const auto date = civil(Day).value("date");
        const auto temp = QJsonObject{{"dailySleepTemperatureDerivations",
                                       QJsonObject{{"date", date},
                                                   {"nightlyTemperatureCelsius", 33.5},
                                                   {"baselineTemperatureCelsius", 34.0}}}};
        QCOMPARE(parse(13, Day, {200, encode({{"dataPoints", QJsonArray{temp}}})}).value, 9950);
        const auto fitness = QJsonObject{
            {"dailyVo2Max", QJsonObject{{"date", date}, {"vo2Max", 42.5}, {"estimated", true}}}};
        const auto metric = parse(15, Day, {200, encode({{"dataPoints", QJsonArray{fitness}}})});
        QCOMPARE(metric.value, 43);
        QVERIFY(metric.estimated);
        FakeManager manager;
        const auto  cancelled = fetchSession(Day, "synthetic.token", manager, [] { return true; });
        QCOMPARE(manager.calls, 0);
        QCOMPARE(cancelled.metrics.value(0).status, Status::Held);
        manager.payload             = rollup({bucket("steps", "countSum", "7420")}).body;
        manager.denyAt              = 14;
        const auto revokedInHistory = fetchSession(Day, "synthetic.token", manager);
        QVERIFY(manager.calls >= 14 && manager.calls <= 15);
        QCOMPARE(revokedInHistory.metrics.value(0).status, Status::Denied);
        QVERIFY(!revokedInHistory.fetchedAt.isValid());
        auto primary               = sleepRow(true, Day, "462");
        auto sleep                 = primary.value("sleep").toObject();
        auto summary               = sleep.value("summary").toObject();
        summary["stagesSummary"]   = QJsonArray{QJsonObject{{"type", "LIGHT"}, {"minutes", "282"}},
                                                QJsonObject{{"type", "DEEP"}, {"minutes", "84"}}};
        sleep["summary"]           = summary;
        auto interval              = sleep.value("interval").toObject();
        auto start                 = civil(Day.addDays(-1));
        start["time"]              = QJsonObject{{"hours", 23}, {"minutes", 10}};
        auto end                   = civil(Day);
        end["time"]                = QJsonObject{{"hours", 7}, {"minutes", 30}};
        interval["civilStartTime"] = start;
        interval["civilEndTime"]   = end;
        sleep["interval"]          = interval;
        primary["sleep"]           = sleep;
        const auto result          = read(Day, [&](const Request &plan) {
            return plan.url.path().contains("/sleep/") ? sleepRows({primary}) : Response{200, "{}"};
        });
        QCOMPARE(result.descriptions.value(3), QString::fromUtf8("Light 4h 42m · Deep 1h 24m"));
        QCOMPARE(result.descriptions.value(10), QString::fromUtf8("23:10 – 07:30"));
        QVERIFY(result.fetchedAt.isValid());
    }

    void sessionAndTransport() {
        QVERIFY(validToken("synthetic.token-~_"));
        QVERIFY(validToken("opaque.token+/=="));
        QVERIFY(!validToken({}));
        QVERIFY(!validToken("line\nbreak"));
        QVERIFY(!validToken(QByteArray(4097, 'x')));
        int        calls   = 0;
        const auto revoked = read(Day, [&](const Request &) {
            return ++calls == 2 ? Response{401, {}} : Response{200, "{}"};
        });
        QCOMPARE(calls, 2);
        for (const auto &metric : revoked.metrics)
            QCOMPARE(metric.status, Status::Denied);
        FakeManager manager;
        QVERIFY(!fetchSession(Day, {}, manager).date.isValid());
        QCOMPARE(manager.calls, 0);
        const auto result = fetchSession(Day, "synthetic.token", manager);
        QCOMPARE(manager.calls, 23);
        QCOMPARE(result.metrics.value(0).status, Status::Missing);
        manager.status = 403;
        QCOMPARE(fetchSession(Day, "synthetic.token", manager).metrics.value(1).status,
                 Status::Denied);
        manager.status = 302;
        QCOMPARE(fetchSession(Day, "synthetic.token", manager).metrics.value(2).status,
                 Status::Held);
        manager.status  = 200;
        manager.payload = QByteArray(524289, 'x');
        QCOMPARE(fetchSession(Day, "synthetic.token", manager).metrics.value(7).status,
                 Status::Held);
    }

    void physicalSleepAndWakeDate() {
        auto       main     = sleepRow(true, Day, "462");
        auto       sleep    = main.value("sleep").toObject();
        const auto physical = QJsonObject{{"startTime", "2026-12-25T03:10:00Z"},
                                          {"startUtcOffset", "-18000s"},
                                          {"endTime", "2026-12-25T12:30:00Z"},
                                          {"endUtcOffset", "-18000s"}};
        sleep["interval"]   = physical;
        main["sleep"]       = sleep;
        QCOMPARE(parse(2, Day, sleepRows({main})).value, 462);
        QCOMPARE(parse(2, Day.addDays(-1), sleepRows({main})).status, Status::Held);
        const auto result = read(Day, [&](const Request &request) {
            return request.url.path().contains("/sleep/") ? sleepRows({main}) : Response{200, "{}"};
        });
        QCOMPARE(result.descriptions.value(10), QString::fromUtf8("22:10 – 07:30"));
        auto changed       = physical;
        changed["endTime"] = "2026-12-26T02:00:00Z";
        sleep["interval"]  = changed;
        main["sleep"]      = sleep;
        QCOMPARE(parse(2, Day, sleepRows({main})).value,
                 462); // UTC next day, local wake still selected day.
        for (const auto offset : {"", "99999s", "1.5s", "invalid"}) {
            changed["endUtcOffset"] = offset;
            sleep["interval"]       = changed;
            main["sleep"]           = sleep;
            QCOMPARE(parse(2, Day, sleepRows({main})).status, Status::Held);
        }
        changed            = physical;
        changed["endTime"] = "2026-12-25T12:30:00";
        sleep["interval"]  = changed;
        main["sleep"]      = sleep;
        QCOMPARE(parse(2, Day, sleepRows({main})).status,
                 Status::Held); // No implicit host timezone.
        changed            = physical;
        changed["endTime"] = "not-a-dateZ";
        sleep["interval"]  = changed;
        main["sleep"]      = sleep;
        QCOMPARE(parse(2, Day, sleepRows({main})).status, Status::Held);
        for (const auto &time : {QJsonValue("invalid"), QJsonValue(QJsonObject{{"hours", 25}}),
                                 QJsonValue(QJsonObject{{"minutes", 1.5}})}) {
            auto end                = civil(Day);
            end["time"]             = time;
            changed                 = physical;
            changed["civilEndTime"] = end;
            sleep["interval"]       = changed;
            main["sleep"]           = sleep;
            QCOMPARE(parse(2, Day, sleepRows({main})).status, Status::Held);
        }
    }

    void temperatureAvailabilityAndDiagnostics() {
        const auto date     = civil(Day).value("date");
        const auto parseRow = [&](const QJsonObject &row) {
            const QJsonObject point{{"dailySleepTemperatureDerivations", row}};
            return parse(13, Day, sleepRows({point}));
        };
        const QJsonObject complete{{"date", date},
                                   {"nightlyTemperatureCelsius", 33.5},
                                   {"baselineTemperatureCelsius", 34.0}};
        QCOMPARE(parseRow(complete).value, 9950);
        auto row                          = complete;
        row["baselineTemperatureCelsius"] = 33.5;
        QCOMPARE(parseRow(row).value, 10000); // An explicit true zero delta is available.
        for (const auto &absent :
             {QJsonValue(QJsonValue::Undefined), QJsonValue(QJsonValue::Null)}) {
            row                               = complete;
            row["baselineTemperatureCelsius"] = absent;
            const auto value                  = parseRow(row);
            QCOMPARE(value.status, Status::Missing);
            QCOMPARE(value.issue, Issue::BaselineUnavailable);
            QVERIFY(issueText(value).contains("baseline not provided"));
        }
        for (const auto &field : {"nightlyTemperatureCelsius", "baselineTemperatureCelsius"}) {
            for (const auto &invalid : {QJsonValue("NaN"), QJsonValue("Infinity"),
                                        QJsonValue("synthetic-private"), QJsonValue(true)}) {
                row              = complete;
                row[field]       = invalid;
                const auto value = parseRow(row);
                QCOMPARE(value.status, Status::Held);
                QCOMPARE(value.issue, Issue::TemperatureFields);
                QVERIFY(issueText(value).contains("fields failed validation"));
                QVERIFY(!issueText(value).contains("synthetic-private"));
            }
        }
        row = complete;
        row.remove("nightlyTemperatureCelsius");
        QCOMPARE(parseRow(row).issue, Issue::TemperatureFields);
        row                              = complete;
        row["nightlyTemperatureCelsius"] = QJsonValue(QJsonValue::Null);
        QCOMPARE(parseRow(row).issue, Issue::TemperatureFields);
        row                              = complete;
        row["nightlyTemperatureCelsius"] = 100.0;
        const auto outOfRange            = parseRow(row);
        QCOMPARE(outOfRange.status, Status::Held);
        QCOMPARE(outOfRange.issue, Issue::TemperatureDifference);
        QVERIFY(issueText(outOfRange).contains("difference failed validation"));
        row                  = complete;
        row["date"]          = civil(Day.addDays(-1)).value("date");
        const auto wrongDate = parseRow(row);
        QCOMPARE(wrongDate.status, Status::Missing);
        QCOMPARE(wrongDate.issue, Issue::NoMatchingRecordDate);
        QVERIFY(wrongDate.temperatureDateFiltered);
        QVERIFY(issueText(wrongDate).contains("No matching temperature record"));
        const QJsonObject point{{"dailySleepTemperatureDerivations", complete}};
        const auto        duplicate =
            parse(13, Day, {200, encode({{"dataPoints", QJsonArray{point, point}}})});
        QCOMPARE(duplicate.status, Status::Multiple);
        QCOMPARE(duplicate.recordCount, 2);
        QCOMPARE(duplicate.readings, QList<qint64>({9950}));
        QVERIFY(hasReadings(duplicate));
        const QJsonObject resting{
            {"dailyRestingHeartRate", QJsonObject{{"date", date}, {"beatsPerMinute", "61"}}}};
        const auto otherDuplicate = parse(4, Day, sleepRows({resting, resting}));
        QCOMPARE(otherDuplicate.issue, Issue::MultipleDailyRecords);
        QVERIFY(issueText(otherDuplicate).contains("Multiple daily records"));
    }

    void multipleTemperatureRecordsAreNotAveragedOrSelected() {
        const auto point = [&](double nightly, const QJsonValue &baseline, QDate day = Day) {
            return QJsonObject{{"dailySleepTemperatureDerivations",
                                QJsonObject{{"date", civil(day).value("date")},
                                            {"nightlyTemperatureCelsius", nightly},
                                            {"baselineTemperatureCelsius", baseline}}}};
        };
        const auto first     = point(33.5, 34.0);
        const auto second    = point(31.25, 31.0);
        const auto parseRows = [&](const QJsonArray &rows) {
            return parse(13, Day, sleepRows(rows));
        };
        auto metric = parseRows({second, first});
        QCOMPARE(metric.status, Status::Multiple);
        QCOMPARE(metric.value, -1); // No single representative value is invented.
        QCOMPARE(metric.readings, QList<qint64>({9950, 10025}));
        QCOMPARE(metric.recordCount, 2);
        QCOMPARE(metric.missingBaselines, 0);
        QCOMPARE(parseRows({first, second}).readings, metric.readings);
        QCOMPARE(parseRows({first, point(32.5, 33.0)}).readings, QList<qint64>({9950}));
        const auto noBaseline = point(33.0, QJsonValue(QJsonValue::Null));
        metric                = parseRows({first, noBaseline});
        QCOMPARE(metric.status, Status::Multiple);
        QCOMPARE(metric.readings, QList<qint64>({9950}));
        QCOMPARE(metric.recordCount, 2);
        QCOMPARE(metric.missingBaselines, 1);
        QCOMPARE(parseRows({noBaseline, noBaseline}).issue, Issue::BaselineUnavailable);
        QCOMPARE(parseRows({}).status, Status::Missing);
        const auto filtered = parseRows({first, point(30.0, 31.0, Day.addDays(-1))});
        QCOMPARE(filtered.status, Status::Available);
        QCOMPARE(filtered.value, 9950);
        QCOMPARE(filtered.recordCount, 1);
        QVERIFY(filtered.temperatureDateFiltered);
        QCOMPARE(parseRows({first, point(30.0, "invalid")}).issue, Issue::TemperatureFields);
        QCOMPARE(parseRows({first, point(100.0, 30.0)}).issue, Issue::TemperatureDifference);
        QJsonArray tooMany;
        for (int i = 0; i < 201; ++i)
            tooMany.append(first);
        QCOMPARE(parseRows(tooMany).issue, Issue::Incomplete);
        QVERIFY(!hasReadings({Status::Multiple}));
        QVERIFY(!hasReadings({Status::Held}));

        FakeManager manager;
        int         pages = 0;
        manager.handler   = [&](const QNetworkRequest &request, const QByteArray &) {
            if (!request.url().path().contains("/daily-sleep-temperature-derivations/") ||
                !request.url().path().endsWith(":reconcile"))
                return Response{200, "{}"};
            ++pages;
            return request.url().query().contains("pageToken") ?
                sleepRows({second}) :
                Response{200,
                         encode({{"dataPoints", QJsonArray{first}},
                                 {"nextPageToken", "synthetic-temperature-page"}})};
        };
        const auto result = fetchSession(Day, "synthetic.token", manager);
        QCOMPARE(pages, 2);
        QCOMPARE(result.requestCount, 24);
        QVERIFY(manager.peak <= 3);
        QCOMPARE(result.metrics.value(13).readings, QList<qint64>({9950, 10025}));
        QVERIFY(result.metrics.value(13).fetchedAt.isValid());
        QVERIFY(result.fetchedAt.isValid());
        QVERIFY(!result.incomplete);
    }

    void temperatureDateWindowFilteringAcrossSync() {
        const auto point = [](QDate day, const QString &name, const QString &platform,
                              double nightly) {
            auto row = originDaily(13, name, platform);
            row["dailySleepTemperatureDerivations"] =
                QJsonObject{{"date", civil(day).value("date")},
                            {"nightlyTemperatureCelsius", nightly},
                            {"baselineTemperatureCelsius", 34.0}};
            return row;
        };
        const auto matching         = point(Day, "same-date", "FITBIT", 33.5);
        const auto yesterday        = point(Day.addDays(-1), "previous-date", "HEALTH_KIT", 34.5);
        const auto tomorrow         = point(Day.addDays(1), "next-date", "FITBIT", 35.0);
        auto       reconciled       = matching;
        reconciled["dataPointName"] = reconciled.take("name");
        reconciled.remove("dataSource");
        FakeManager manager;
        bool        filtersExact = true;
        manager.handler          = [&](const QNetworkRequest &request, const QByteArray &) {
            const auto path = request.url().path();
            if (!path.contains("/daily-sleep-temperature-derivations/"))
                return Response{200, "{}"};
            const auto filter = QUrlQuery(request.url()).queryItemValue("filter");
            filtersExact      = filtersExact &&
                filter ==
                    QStringLiteral("daily_sleep_temperature_derivations.date >= \"2026-12-25\" AND "
                                   "daily_sleep_temperature_derivations.date < \"2026-12-26\"");
            if (path.endsWith(":reconcile")) {
                if (!QUrlQuery(request.url()).hasQueryItem("pageToken"))
                    return Response{200,
                                    encode({{"dataPoints", QJsonArray{yesterday}},
                                            {"nextPageToken", "date-page"}})};
                return sleepRows({reconciled, tomorrow});
            }
            return sleepRows({yesterday, matching, tomorrow});
        };
        const auto result = fetchSession(Day, "synthetic.token", manager);
        QVERIFY(filtersExact);
        QCOMPARE(result.metrics.size(), 13);
        QCOMPARE(result.sourceCategories, 8);
        QCOMPARE(result.sourceExpected, 8);
        QVERIFY(!result.incomplete);
        QCOMPARE(result.sourceState, SourceState::Complete);
        const auto metric = result.metrics.value(13);
        QCOMPARE(metric.status, Status::Available);
        QCOMPARE(metric.value, 9950);
        QCOMPARE(metric.recordCount, 1);
        QVERIFY(metric.temperatureDateFiltered);
        QVERIFY(result.sourceTemperatureDateFiltered);
        QCOMPARE(result.sourceRecordCount, 1);
        QCOMPARE(result.origins.size(), 1);
        QCOMPARE(result.origins.first().label, QStringLiteral("Fitbit"));
        QCOMPARE(metric.origin, QStringLiteral("Fitbit"));
        QVERIFY(result.sourceFailures.isEmpty());
        QCOMPARE(result.requestCount, 24);
        QVERIFY(manager.peak <= 3);
        // Selection for yesterday must not borrow the current day's reading.
        const auto older = parse(13, Day.addDays(-1), sleepRows({matching, yesterday, tomorrow}));
        QCOMPARE(older.value, 10050);
        QCOMPARE(older.recordCount, 1);
        auto missing = parse(13, Day, sleepRows({yesterday, tomorrow}));
        QCOMPARE(missing.status, Status::Missing);
        QCOMPARE(missing.issue, Issue::NoMatchingRecordDate);
        QVERIFY(!hasReadings(missing));
        QVERIFY(missing.temperatureDateFiltered);
        auto originResult = origins({{13, {yesterday, tomorrow}}});
        QCOMPARE(originResult.sourceState, SourceState::Complete);
        QCOMPARE(originResult.sourceCategories, 8);
        QCOMPARE(originResult.sourceRecordCount, 0);
        QVERIFY(originResult.sourceTemperatureDateFiltered);
        QVERIFY(originResult.origins.isEmpty());
        // Malformed dates must still hold both reads atomically. No fallback
        // to the response order, provider identity, or a phone-local date.
        for (const auto &badDate :
             QJsonArray{QJsonValue(QJsonValue::Null), "2026-12-25",
                        QJsonObject{{"year", 2026}, {"month", 12}},
                        QJsonObject{{"year", 2026}, {"month", 12}, {"day", 25.5}},
                        QJsonObject{{"year", 2026}, {"month", 2}, {"day", 30}}}) {
            auto bad       = matching;
            auto fields    = bad.value("dailySleepTemperatureDerivations").toObject();
            fields["date"] = badDate;
            bad["dailySleepTemperatureDerivations"] = fields;
            const auto failed                       = parse(13, Day, sleepRows({matching, bad}));
            QCOMPARE(failed.status, Status::Held);
            QCOMPARE(failed.issue, Issue::InvalidRecordDate);
            QCOMPARE(failed.check, Check::RecordDate);
            QVERIFY(!hasReadings(failed));
            const auto badOrigin = origins({{13, {yesterday, matching, bad}}});
            QCOMPARE(badOrigin.sourceState, SourceState::Partial);
            QCOMPARE(badOrigin.sourceCategories, 7);
            QCOMPARE(badOrigin.sourceRecordCount, 0);
            QCOMPARE(badOrigin.sourceFailures.value(13).issue, Issue::InvalidRecordDate);
            QCOMPARE(badOrigin.sourceFailures.value(13).check, Check::RecordDate);
            QVERIFY(!badOrigin.sourceTemperatureDateFiltered);
        }
        auto bad    = matching;
        auto fields = bad.value("dailySleepTemperatureDerivations").toObject();
        fields.remove("date");
        bad["dailySleepTemperatureDerivations"] = fields;
        QCOMPARE(parse(13, Day, sleepRows({bad})).issue, Issue::InvalidRecordDate);
        QCOMPARE(parse(13, Day, sleepRows({QJsonObject{}})).check, Check::PayloadObject);
        QCOMPARE(parse(13, Day, sleepRows({42})).check, Check::RowObject);
        auto conflict    = yesterday;
        conflict["name"] = matching.value("name");
        QCOMPARE(origins({{13, {matching, conflict}}}).sourceFailures.value(13).check,
                 Check::ConflictingResource);
        QCOMPARE(
            parse(13, Day,
                  {200,
                   encode({{"dataPoints", QJsonArray{matching}}, {"nextPageToken", "incomplete"}})})
                .check,
            Check::PageToken);
    }

    void originPlansUseOnlyFixedReadOnlyLists() {
        const auto plans = Sources::plans(Day);
        QCOMPARE(plans.size(), 8);
        QVERIFY(Sources::plans({}).isEmpty());
        for (auto it = plans.cbegin(); it != plans.cend(); ++it) {
            const auto url = it->url;
            QCOMPARE(url.scheme(), QStringLiteral("https"));
            QCOMPARE(url.host(), QStringLiteral("health.googleapis.com"));
            QCOMPARE(url.path(),
                     QStringLiteral("/v4/users/me/dataTypes/%1/dataPoints")
                         .arg(QString::fromUtf8(sh_provider_field(it.key(), 0))));
            QVERIFY(it->body.isEmpty());
            const QUrlQuery query(url);
            QVERIFY(!query.hasQueryItem("dataSourceFamily"));
            QVERIFY(query.queryItemValue("filter").contains(Day.toString(Qt::ISODate)));
            QVERIFY(query.hasQueryItem("pageSize"));
        }
    }

    void exactOriginLinkAndIndividualSleepRecords() {
        auto primary                = originSleep("primary", "FITBIT", "Synthetic tracker", 420);
        auto other                  = originSleep("other", "HEALTH_KIT", "", 400);
        auto reconciled             = primary;
        reconciled["dataPointName"] = reconciled.take("name");
        reconciled.remove("dataSource");
        Sources::Context context;
        Sources::remember(context, 2, reconciled);
        QCOMPARE(context.selected.size(), 1);
        auto result = origins({{2, {primary, other}}}, context);
        QCOMPARE(result.sourceState, SourceState::Complete);
        QCOMPARE(result.sourceCategories, 8);
        QCOMPARE(result.sourceRecordCount, 2);
        QCOMPARE(result.origins.size(), 2);
        QCOMPARE(result.sleepRecords.size(), 2);
        QVERIFY(result.sleepRecords.first().selected);
        QCOMPARE(result.sleepRecords.first().minutes, 420);
        QCOMPARE(result.sleepRecords.first().schedule, QString::fromUtf8("23:00 – 07:00"));
        QCOMPARE(result.metrics.value(2).origin, QString::fromUtf8("Fitbit · Synthetic tracker"));
        QCOMPARE(result.sleepRecords.last().origin, QStringLiteral("Apple Health"));
        QCOMPARE(result.metrics.value(2).value,
                 420); // Individual records never replace/add to the summary.
        QVERIFY(!result.origins.last().label.contains("Air"));
        for (int mode = 0; mode < 4; ++mode) {
            auto mismatch = reconciled;
            if (mode == 0)
                mismatch.remove("dataPointName");
            if (mode == 1)
                mismatch["dataPointName"] = "users/me/dataTypes/sleep/dataPoints/different";
            if (mode == 2)
                mismatch["dataPointName"] = "https://untrusted.invalid/path";
            if (mode == 3) {
                auto group        = mismatch.value("sleep").toObject();
                group["extra"]    = true;
                mismatch["sleep"] = group;
            }
            Sources::Context unmatched;
            Sources::remember(unmatched, 2, mismatch);
            result = origins({{2, {primary}}}, unmatched);
            QVERIFY(result.metrics.value(2).origin.isEmpty());
            QVERIFY(!result.sleepRecords.first().selected);
        }
    }

    void originVocabularyUnknownAndPrivateNameBoundaries() {
        QJsonArray rows;
        for (int platform = 0; platform < 8; ++platform)
            rows.append(originDaily(4, QString::number(platform),
                                    QString::fromUtf8(sh_source_text(platform, 0))));
        auto result = origins({{4, rows}});
        QCOMPARE(result.origins.size(), 8);
        QCOMPARE(result.unknownOrigins, 0);
        for (const auto &group : result.origins) {
            QVERIFY(!group.label.contains("Watch"));
            QCOMPARE(group.records, 1);
            QVERIFY(group.categories.contains(4));
        }
        rows                  = {};
        auto unknown          = originDaily(4, "future", "FUTURE_PLATFORM");
        unknown["dataSource"] = QJsonObject{
            {"platform", "FUTURE_PLATFORM"},
            {"application",
             QJsonObject{{"packageName", "private.app"}, {"webClientId", "private-id"}}}};
        rows.append(unknown);
        for (const auto &name : {QString(""), QString("  "), QString(81, 'x'),
                                 QString("line\nbreak"), QString("<b>Synthetic</b>")}) {
            auto row = originDaily(4, QString::number(rows.size()), "FITBIT");
            row["dataSource"] =
                QJsonObject{{"platform", "FITBIT"}, {"device", QJsonObject{{"displayName", name}}}};
            rows.append(row);
        }
        auto absent = originDaily(4, "absent", "");
        absent.remove("dataSource");
        rows.append(absent);
        result = origins({{4, rows}});
        QCOMPARE(result.unknownOrigins, 2);
        QCOMPARE(result.origins.size(), 3);
        for (const auto &group : result.origins) {
            QVERIFY(!group.label.contains("private"));
            QVERIFY(!group.label.contains('\n'));
            QVERIFY(group.label.size() < 100);
        }
        QVERIFY(result.origins.last().label == "Origin not reported");
    }

    void originDuplicatesInvalidRowsAndCategoryAtomicity() {
        const auto row = originDaily(4, "same", "FITBIT");
        QCOMPARE(origins({{4, {row, row}}}).sourceRecordCount, 1);
        auto unnamed = row;
        unnamed.remove("name");
        QCOMPARE(origins({{4, {unnamed, unnamed}}}).sourceRecordCount, 2);
        auto conflict          = row;
        conflict["dataSource"] = QJsonObject{{"platform", "HEALTH_KIT"}};
        auto wrong             = row;
        wrong["dailyRestingHeartRate"] =
            QJsonObject{{"date", civil(Day.addDays(-1)).value("date")}};
        for (const auto &invalid : QJsonArray{
                 conflict, wrong, 42, QJsonObject{{"dailyRestingHeartRate", 3}}, QJsonObject{}}) {
            const auto result = origins({{4, {row, invalid}}});
            QCOMPARE(result.sourceState, SourceState::Partial);
            QCOMPARE(result.sourceCategories, 7);
            QCOMPARE(result.sourceRecordCount, 0);
            QVERIFY(result.origins.isEmpty());
            QCOMPARE(result.metrics.value(2).value, 420);
        }
        auto exercise = originDaily(9, "exercise", "FITBIT");
        exercise["exercise"] =
            QJsonObject{{"interval", QJsonObject{{"civilStartTime", civil(Day)}}}};
        const auto exerciseResult = origins({{9, {exercise}}});
        QCOMPARE(exerciseResult.sourceState, SourceState::Complete);
        QCOMPARE(exerciseResult.sourceRecordCount, 1);
    }

    void individualSleepValidationAndBounds() {
        const auto valid    = originSleep("valid", "HEALTH_KIT", "", 390);
        auto       check    = [&](const QJsonObject &row) { return origins({{2, {row}}}); };
        auto       optional = valid;
        auto       sleep    = optional.value("sleep").toObject();
        sleep.remove("summary");
        optional["sleep"] = sleep;
        QCOMPARE(check(optional).sleepRecords.first().minutes, -1);
        sleep["summary"]  = QJsonObject{};
        optional["sleep"] = sleep;
        QCOMPARE(check(optional).sleepRecords.first().minutes, -1);
        for (const auto &summary : QJsonArray{false, QJsonObject{{"minutesAsleep", 20}},
                                              QJsonObject{{"minutesAsleep", "bad"}},
                                              QJsonObject{{"minutesAsleep", "-1"}}}) {
            sleep["summary"]  = summary;
            optional["sleep"] = sleep;
            QCOMPARE(check(optional).sourceState, SourceState::Partial);
            QVERIFY(check(optional).sleepRecords.isEmpty());
        }
        for (int mode = 0; mode < 3; ++mode) {
            auto bad      = valid;
            auto group    = bad.value("sleep").toObject();
            auto interval = group.value("interval").toObject();
            interval["civilStartTime"] =
                mode == 0 ? QJsonObject{} : civil(mode == 1 ? Day.addDays(1) : Day.addDays(-3));
            group["interval"] = interval;
            bad["sleep"]      = group;
            QCOMPARE(check(bad).sourceState, SourceState::Partial);
        }
        QJsonArray rows;
        for (int i = 0; i < 20; ++i)
            rows.append(originSleep(QString::number(i), "FITBIT", QString::number(i), 390));
        const auto result = origins({{2, rows}});
        QCOMPARE(result.sourceRecordCount, 20);
        QCOMPARE(result.origins.size(), 16);
        QCOMPARE(result.omittedOrigins, 4);
        QCOMPARE(result.sleepRecords.size(), 8);
        QCOMPARE(result.omittedSleepRecords, 12);
    }

    void partialSyncRetainsCategorySpecificCheckpoints() {
        // Reproduce the 12/13 and 7/8 shape with synthetic exercise data.
        // This fixture does not imply that exercise failed on the live device.
        FakeManager manager;
        manager.handler = [](const QNetworkRequest &request, const QByteArray &) {
            if (request.url().path().contains("/exercise/"))
                return sleepRows(
                    {QJsonObject{{"exercise", QJsonObject{{"interval", QJsonObject{}}}}}});
            return Response{200, "{}"};
        };
        const auto result  = fetchSession(Day, "synthetic.token", manager);
        int        checked = 0;
        for (const auto &metric : result.metrics)
            if (metric.status != Status::Held && metric.status != Status::Denied)
                ++checked;
        QCOMPARE(checked, 12);
        QCOMPARE(result.metrics.size(), 13);
        QCOMPARE(result.sourceCategories, 7);
        QCOMPARE(result.sourceExpected, 8);
        QCOMPARE(result.metrics.value(9).issue, Issue::InvalidResponse);
        QCOMPARE(result.metrics.value(9).check, Check::SessionTime);
        QCOMPARE(result.sourceFailures.size(), 1);
        QCOMPARE(result.sourceFailures.value(9).issue, Issue::InvalidResponse);
        QCOMPARE(result.sourceFailures.value(9).check, Check::SessionTime);
        QCOMPARE(checkText(Check::SessionTime), QStringLiteral("session-time"));
        QCOMPARE(collectPages(
                     Sources::plans(Day).value(9),
                     [](const Request &) { return Response{200, "{bad"}; }, "dataPoints")
                     .check,
                 Check::JsonObject);
        QCOMPARE(collectPages(
                     Sources::plans(Day).value(9),
                     [](const Request &) { return Response{200, "{\"dataPoints\":false}"}; },
                     "dataPoints")
                     .check,
                 Check::RecordArray);
        const auto badDate           = originDaily(4, "synthetic", "FITBIT");
        auto       row               = badDate;
        row["dailyRestingHeartRate"] = QJsonObject{{"date", civil(Day.addDays(-1)).value("date")}};
        const auto originResult      = origins({{4, {row}}});
        QCOMPARE(originResult.sourceFailures.value(4).check, Check::RecordDate);
    }

    void originPageFailuresAndAccessChanges() {
        const auto plan = Sources::plans(Day).value(2);
        for (const auto &body :
             {QByteArray("[]"), QByteArray("{bad"), QByteArray("{\"dataPoints\":false}"),
              QByteArray(512 * 1024 + 1, 'x')}) {
            Summary result{Day, {}};
            Sources::read(result, {}, [&](const Request &) { return Response{200, body}; });
            QCOMPARE(result.sourceState, SourceState::Partial);
            QVERIFY(result.origins.isEmpty());
        }
        int  calls = 0;
        auto fetch = [&](const Request &) {
            ++calls;
            return Response{200, encode({{"nextPageToken", "loop"}})};
        };
        QCOMPARE(collectPages(plan, fetch, "dataPoints").issue, Issue::Incomplete);
        QCOMPARE(calls, 2);
        calls = 0;
        QCOMPARE(collectPages(
                     plan,
                     [&](const Request &) {
                         return Response{200,
                                         encode({{"nextPageToken", QString::number(++calls)}})};
                     },
                     "dataPoints")
                     .issue,
                 Issue::Incomplete);
        QCOMPARE(calls, 8);
        QJsonArray rows;
        for (int i = 0; i < 201; ++i)
            rows.append(QJsonObject{});
        QCOMPARE(collectPages(
                     plan, [&](const Request &) { return sleepRows(rows); }, "dataPoints")
                     .issue,
                 Issue::Incomplete);
        for (const auto status : {401, 403}) {
            FakeManager manager;
            manager.handler = [=](const QNetworkRequest &request, const QByteArray &) {
                if (request.url().path().endsWith("/dataPoints"))
                    return Response{status, "private"};
                return rollup({bucket("steps", "countSum", "1234")});
            };
            const auto result = fetchSession(Day, "synthetic.token", manager);
            QCOMPARE(result.sourceState, SourceState::Denied);
            QVERIFY(result.origins.isEmpty() && result.sleepRecords.isEmpty() &&
                    result.history.isEmpty());
            QVERIFY(!result.fetchedAt.isValid());
            for (const auto &metric : result.metrics)
                QCOMPARE(metric.status, Status::Denied);
            QCOMPARE(manager.active, 0);
        }
    }

    void networkLinksOnlyIdenticalPrimaryContentAfterSummaryReads() {
        const auto raw              = originSleep("primary", "HEALTH_KIT", "Synthetic device", 420);
        auto       reconciled       = raw;
        reconciled["dataPointName"] = reconciled.take("name");
        reconciled.remove("dataSource");
        const auto daily                 = originDaily(4, "daily", "FITBIT");
        auto       dailyReconciled       = daily;
        dailyReconciled["dataPointName"] = dailyReconciled.take("name");
        dailyReconciled.remove("dataSource");
        auto group              = dailyReconciled.value("dailyRestingHeartRate").toObject();
        group["beatsPerMinute"] = 63.0;
        dailyReconciled["dailyRestingHeartRate"] = group;
        FakeManager manager;
        bool        originsAfterSummaries = true;
        manager.handler = [&](const QNetworkRequest &request, const QByteArray &) {
            const auto path    = request.url().path();
            const bool rawList = path.endsWith("/dataPoints");
            if (rawList)
                originsAfterSummaries = originsAfterSummaries && manager.calls >= 16;
            if (path.contains("/sleep/"))
                return sleepRows({rawList ? raw : reconciled});
            if (path.contains("/daily-resting-heart-rate/"))
                return sleepRows({rawList ? daily : dailyReconciled});
            return Response{200, "{}"};
        };
        const auto result = fetchSession(Day, "synthetic.token", manager);
        QVERIFY(originsAfterSummaries);
        QCOMPARE(result.requestCount, 23);
        QCOMPARE(result.metrics.value(2).origin,
                 QString::fromUtf8("Apple Health · Synthetic device"));
        QVERIFY(result.metrics.value(4)
                    .origin.isEmpty()); // Numeric representation differs: no value-only guess.
        QCOMPARE(result.sleepRecords.size(), 1);
        QVERIFY(result.sleepRecords.first().selected);
    }

    void optionalOriginsShareRefreshBudgetAndDoNotDiscardTotals() {
        FakeManager manager;
        manager.handler = [&](const QNetworkRequest &request, const QByteArray &) {
            if (request.url().path().endsWith("/dataPoints"))
                return Response{500, {}};
            return request.url().path().contains("/steps/") ?
                rollup({bucket("steps", "countSum", "1234")}) :
                Response{200, "{}"};
        };
        auto result = fetchSession(Day, "synthetic.token", manager);
        QCOMPARE(result.metrics.value(0).value, 1234);
        QCOMPARE(result.sourceState, SourceState::Partial);
        QVERIFY(!result.origins.size());
        QVERIFY(manager.peak <= 3);
        FakeManager slow;
        slow.delay = 10;
        result     = fetchSession(Day, "synthetic.token", slow, {}, {200, 55});
        QVERIFY(result.elapsedMs < 500);
        QVERIFY(slow.calls <= 18); // Origin work uses what remains, not a second total deadline.
        QCOMPARE(result.sourceState, SourceState::Partial);
        QCOMPARE(slow.active, 0);
    }

    void boundedParallelRefreshAndHistory() {
        FakeManager manager;
        manager.delay     = 5;
        int stepRanges    = 0;
        int restingRanges = 0;
        manager.handler   = [&](const QNetworkRequest &request, const QByteArray &body) {
            const auto path  = request.url().path();
            const auto range = QJsonDocument::fromJson(body).object().value("range").toObject();
            if (path.contains("/steps/") && range.value("start") == civil(Day.addDays(-6))) {
                ++stepRanges;
                QJsonArray rows;
                for (int i = 6; i >= 0; --i) {
                    auto row              = bucket("steps", "countSum", QString::number(1000 + i));
                    row["civilStartTime"] = civil(Day.addDays(-i));
                    row["civilEndTime"]   = civil(Day.addDays(-i + 1));
                    rows.append(row);
                }
                return rollup(rows);
            }
            if (path.contains("/daily-resting-heart-rate/") &&
                request.url().query().contains(Day.addDays(-6).toString(Qt::ISODate))) {
                ++restingRanges;
                QJsonArray rows;
                for (int i = 0; i < 7; ++i)
                    rows.append(
                        QJsonObject{{"dailyRestingHeartRate",
                                     QJsonObject{{"date", civil(Day.addDays(-i)).value("date")},
                                                 {"beatsPerMinute", "63"}}}});
                return Response{200, encode({{"dataPoints", rows}})};
            }
            return Response{200, "{}"};
        };
        const auto result = fetchSession(Day, "synthetic.token", manager);
        QCOMPARE(manager.calls, 23); // Thirteen categories, two range reads and eight origin lists.
        QCOMPARE(manager.peak, 3);
        QCOMPARE(manager.active, 0);
        QCOMPARE(stepRanges, 1);
        QCOMPARE(restingRanges, 1);
        QCOMPARE(result.history.value(0).size(), 7);
        QCOMPARE(result.history.value(1).size(), 7);
        QCOMPARE(result.requestCount, 23);
        QVERIFY(!result.incomplete);
    }

    void overviewHistoryRetainsMissingDayPositions() {
        FakeManager manager;
        manager.handler = [](const QNetworkRequest &request, const QByteArray &body) {
            const auto path  = request.url().path();
            const auto range = QJsonDocument::fromJson(body).object().value("range").toObject();
            if (path.contains("/steps/") && range.value("start") == civil(Day.addDays(-6))) {
                QJsonArray rows;
                for (const int offset : {6, 3, 0}) {
                    auto row              = bucket("steps", "countSum", offset == 3 ? "0" : "1234");
                    row["civilStartTime"] = civil(Day.addDays(-offset));
                    row["civilEndTime"]   = civil(Day.addDays(1 - offset));
                    rows.append(row);
                }
                return rollup(rows);
            }
            if (path.contains("/daily-resting-heart-rate/") &&
                request.url().query().contains(Day.addDays(-6).toString(Qt::ISODate))) {
                QJsonArray rows;
                for (const int offset : {6, 0})
                    rows.append(QJsonObject{
                        {"dailyRestingHeartRate",
                         QJsonObject{{"date", civil(Day.addDays(-offset)).value("date")},
                                     {"beatsPerMinute", "63"}}}});
                return Response{200, encode({{"dataPoints", rows}})};
            }
            return body.isEmpty() ? sleepRows({}) : rollup({});
        };
        const auto result = fetchSession(Day, "synthetic.token", manager);
        const auto gap    = MissingHistoryReading;
        QCOMPARE(result.history.value(0), QList<qint64>({1234, gap, gap, 0, gap, gap, 1234}));
        QCOMPARE(result.history.value(1), QList<qint64>({63, gap, gap, gap, gap, gap, 63}));
        QVERIFY(!result.incompleteHistory.contains(0) && !result.incompleteHistory.contains(1));
    }

    void timeoutBudgetCancellationAndPrivateDiagnostics() {
        FakeManager manager;
        manager.delay = 50;
        auto result   = fetchSession(Day, "synthetic.token", manager, {}, {5, 1000});
        QCOMPARE(result.metrics.value(0).issue, Issue::Timeout);
        QVERIFY(result.incomplete);
        QVERIFY(issueText(result.metrics.value(0)).contains("timed out"));
        QVERIFY(manager.peak <= 3);
        FakeManager budget;
        budget.delay = 100;
        result       = fetchSession(Day, "synthetic.token", budget, {}, {100, 15});
        QCOMPARE(result.metrics.value(0).issue, Issue::TimeLimit);
        QVERIFY(budget.calls <= 3);
        QVERIFY(result.elapsedMs < 500);
        FakeManager cancel;
        cancel.delay = 200;
        QElapsedTimer clock;
        clock.start();
        result = fetchSession(Day, "synthetic.token", cancel, [&] { return clock.elapsed() >= 5; },
                              {500, 1000});
        QCOMPARE(result.metrics.value(0).issue, Issue::Cancelled);
        QCOMPARE(cancel.active, 0);
        for (int status : {400, 429, 500}) {
            const auto metric = parse(2, Day, {status, "private-response-must-not-be-displayed"});
            QVERIFY(!issueText(metric).contains("private-response"));
            QVERIFY(!issueText(metric).isEmpty());
        }
        QVERIFY(issueText({Status::Held, -1, false, Issue::InvalidResponse}).contains("could not"));
        QVERIFY(issueText({Status::Held, -1, false, Issue::Incomplete}).contains("incomplete"));
        QVERIFY(issueText({Status::Held, -1, false, Issue::Network}).contains("Network"));
        QVERIFY(issueText({Status::Held, -1, false, Issue::TimeLimit}).contains("time limit"));
        QVERIFY(!fetchSession(Day, "synthetic.token", cancel, {}, {0, 100}).date.isValid());
        QVERIFY(!fetchSession(Day, "synthetic.token", cancel, {},
                              {ReadLimits::MaxRequestMs + 1, ReadLimits::MaxTotalMs})
                     .date.isValid());
        QVERIFY(!fetchSession(Day, "synthetic.token", cancel, {}, {10, ReadLimits::MaxTotalMs + 1})
                     .date.isValid());
        FakeManager offline;
        offline.status = 0;
        QCOMPARE(fetchSession(Day, "synthetic.token", offline).metrics.value(0).issue,
                 Issue::Network);
        offline.status         = 200;
        offline.transportError = true;
        QCOMPARE(fetchSession(Day, "synthetic.token", offline).metrics.value(0).issue,
                 Issue::Network);
    }

    void networkPaginationUsesSameBoundedTransport() {
        FakeManager manager;
        int         pages = 0;
        manager.handler   = [&](const QNetworkRequest &request, const QByteArray &) {
            if (!request.url().path().contains("/sleep/") ||
                !request.url().path().endsWith(":reconcile"))
                return Response{200, "{}"};
            ++pages;
            if (!request.url().query().contains("pageToken"))
                return Response{200,
                                encode({{"dataPoints", QJsonArray{sleepRow(false, Day, "20")}},
                                        {"nextPageToken", "synthetic-next"}})};
            return sleepRows({sleepRow(true, Day, "462")});
        };
        const auto result = fetchSession(Day, "synthetic.token", manager);
        QCOMPARE(pages, 2);
        QCOMPARE(result.metrics.value(2).value, 462);
        QCOMPARE(result.requestCount, 24);
        QVERIFY(manager.peak <= 3);
        QCOMPARE(manager.active, 0);
    }
};

QTEST_GUILESS_MAIN(GoogleHealthTest)
#include "google_health_test.moc"
