// SPDX-License-Identifier: Apache-2.0
#include "GoogleHistory.h"
#include "Preferences.h"
#include "Core.h"
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QTemporaryDir>
#include <QUrlQuery>
#include <QtTest>
using namespace GoogleHealth;
namespace {
    const QDate Day(2026, 11, 30);
    QJsonObject civil(QDate day) {
        return {
            {"date", QJsonObject{{"year", day.year()}, {"month", day.month()}, {"day", day.day()}}},
            {"time", QJsonObject{}}};
    }
    QByteArray encoded(const QJsonObject &object) {
        return QJsonDocument(object).toJson(QJsonDocument::Compact);
    }
    Response rows(const QJsonArray &array, bool rollup = false) {
        return {200, encoded({{rollup ? "rollupDataPoints" : "dataPoints", array}})};
    }
    QJsonObject bucket(QDate day, int id, const QJsonValue &value) {
        return {{"civilStartTime", civil(day)},
                {"civilEndTime", civil(day.addDays(1))},
                {QString::fromUtf8(sh_provider_field(id, 1)),
                 QJsonObject{{QString::fromUtf8(sh_provider_field(id, 2)), value}}}};
    }
    QJsonObject daily(QDate day, int id, const QJsonObject &fields) {
        auto value    = fields;
        value["date"] = civil(day).value("date");
        return {{QString::fromUtf8(sh_provider_field(id, 1)), value}};
    }
    QJsonObject sleep(QDate day, bool primary = true) {
        return {{"sleep",
                 QJsonObject{{"interval",
                              QJsonObject{{"civilStartTime", civil(day.addDays(-1))},
                                          {"civilEndTime", civil(day)}}},
                             {"metadata", QJsonObject{{"mainSleep", primary}}},
                             {"summary", QJsonObject{{"minutesAsleep", "420"}}}}}};
    }
    QByteArray readFile(const QString &path) {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly))
            return {};
        return file.readAll();
    }
    void writeFile(const QString &path, const QByteArray &bytes) {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        QCOMPARE(file.write(bytes), bytes.size());
    }
}
class HistoryTest final : public QObject {
    Q_OBJECT
  private slots:
    void plansRespectEachProviderLimit() {
        for (int metric = 0; sh_range_option(0, metric) >= 0; ++metric) {
            const auto id = sh_range_option(0, metric);
            for (const int days : {7, 30, 90}) {
                const auto plans = History::plans(Day, {id, days, true});
                QCOMPARE(plans.size(),
                         (days + sh_range_chunk_days(id) - 1) / sh_range_chunk_days(id));
                for (const auto &plan : plans) {
                    QCOMPARE(plan.url.scheme(), QStringLiteral("https"));
                    QCOMPARE(plan.url.host(), QStringLiteral("health.googleapis.com"));
                    QVERIFY(plan.url.path().startsWith("/v4/users/me/dataTypes/"));
                    if (!plan.body.isEmpty()) {
                        const auto body = QJsonDocument::fromJson(plan.body).object();
                        QCOMPARE(body.value("windowSizeDays").toInt(), 1);
                        QVERIFY(body.value("pageSize").toInt() <= sh_range_chunk_days(id));
                        QVERIFY(body.value("pageSize").toInt() > 0);
                    } else {
                        const QUrlQuery query(plan.url);
                        QVERIFY(query.queryItemValue("filter").contains(" >= "));
                        QVERIFY(query.queryItemValue("filter").contains(" < "));
                        QVERIFY(query.queryItemValue("dataSourceFamily").endsWith("/all-sources"));
                        if (id == 2 || id == 9)
                            QVERIFY(query.queryItemValue("pageSize").toInt() <= 25);
                    }
                }
            }
        }
        QVERIFY(History::plans({}, {0, 7, true}).isEmpty());
        for (const auto query :
             {HistoryQuery{0, 14, true}, HistoryQuery{3, 7, true}, HistoryQuery{0, 7, false}})
            QVERIFY(History::plans(Day, query).isEmpty());
        QCOMPARE(
            History::read(Day, {0, 99, true}, [](const Request &) { return Response{}; }).issue,
            Issue::InvalidResponse);
    }

    void dailyRollupKeepsRealZeroAndMissingDaysDistinct() {
        const auto response =
            rows({bucket(Day, 0, "1234"), bucket(Day.addDays(-29), 0, "0")}, true);
        const auto result =
            History::read(Day, {0, 30, true}, [&](const Request &) { return response; });
        QCOMPARE(result.points.size(), 30);
        QCOMPARE(result.points.first().day, Day.addDays(-29));
        QCOMPARE(result.points.first().metric.status, Status::Available);
        QCOMPARE(result.points.first().metric.value, 0);
        QCOMPARE(result.points[1].metric.status, Status::Missing);
        QCOMPARE(result.points[1].metric.value, -1);
        QCOMPARE(result.points.last().metric.value, 1234);
        QVERIFY(!result.partial);
        const auto duplicates = History::read(Day, {0, 7, true}, [&](const Request &) {
            return rows({bucket(Day, 0, "1"), bucket(Day, 0, "2"), bucket(Day.addDays(-1), 0, "3")},
                        true);
        });
        QVERIFY(duplicates.partial);
        QCOMPARE(duplicates.points.last().metric.status, Status::Held);
        QCOMPARE(duplicates.points[5].metric.value, 3);
    }

    void ninetyDaysUseSevenBoundedChunksNotDailyRequests() {
        int        calls  = 0;
        const auto result = History::read(Day, {1, 90, true}, [&](const Request &plan) {
            ++calls;
            const auto body      = QJsonDocument::fromJson(plan.body).object();
            const auto range     = body.value("range").toObject();
            const auto parseDate = [](const QJsonObject &value) {
                const auto d = value.value("date").toObject();
                return QDate(d.value("year").toInt(), d.value("month").toInt(),
                             d.value("day").toInt());
            };
            auto       start = parseDate(range.value("start").toObject());
            const auto end   = parseDate(range.value("end").toObject());
            QJsonArray array;
            for (; start < end; start = start.addDays(1))
                array.append(bucket(start, 1, 70.0));
            return rows(array, true);
        });
        QCOMPARE(calls, 7);
        QCOMPARE(result.points.size(), 90);
        QCOMPARE(result.points.first().day, Day.addDays(-89));
        QCOMPARE(result.points.last().day, Day);
        for (const auto &point : result.points)
            QCOMPARE(point.metric.value, 70);
    }

    void primarySleepIsGroupedByWakeDateAcrossPages() {
        int        page   = 0;
        const auto result = History::read(Day, {2, 90, true}, [&](const Request &) {
            QJsonArray values;
            const int  first = page * 25;
            for (int i = first; i < qMin(first + 25, 90); ++i)
                values.append(sleep(Day.addDays(-89 + i)));
            QJsonObject object{{"dataPoints", values}};
            if (++page < 4)
                object["nextPageToken"] = QString::number(page);
            return Response{200, encoded(object)};
        });
        QCOMPARE(page, 4);
        QCOMPARE(result.points.size(), 90);
        for (const auto &point : result.points)
            QCOMPARE(point.metric.value, 420);
        const auto nap = History::read(Day, {2, 7, true},
                                       [&](const Request &) { return rows({sleep(Day, false)}); });
        QCOMPARE(nap.points.last().metric.status, Status::Missing);
        const auto two = History::read(
            Day, {2, 7, true}, [&](const Request &) { return rows({sleep(Day), sleep(Day)}); });
        QCOMPARE(two.points.last().metric.status, Status::Held);
        QVERIFY(two.partial);
    }

    void temperatureHistoryFiltersOnlyValidOutsideDates() {
        const auto point = [](QDate day, double nightly) {
            return daily(
                day, 13,
                {{"nightlyTemperatureCelsius", nightly}, {"baselineTemperatureCelsius", 34.0}});
        };
        const auto current  = point(Day, 33.5);
        const auto previous = point(Day.addDays(-1), 34.5);
        const auto outside  = point(Day.addDays(-7), 30.0);
        const auto future   = point(Day.addDays(1), 35.0);
        const auto result   = History::read(Day, {13, 7, true}, [&](const Request &) {
            return rows({future, previous, outside, current});
        });
        QVERIFY(result.temperatureDateFiltered);
        QVERIFY(!result.partial);
        QCOMPARE(result.issue, Issue::None);
        QCOMPARE(result.points.size(), 7);
        QCOMPARE(result.points.last().metric.value, 9950);
        QCOMPARE(result.points[5].metric.value, 10050);
        QCOMPARE(result.points.first().metric.status, Status::Missing);
        auto bad      = current;
        auto value    = bad.value("dailySleepTemperatureDerivations").toObject();
        value["date"] = "invalid";
        bad["dailySleepTemperatureDerivations"] = value;
        const auto held = History::read(Day, {13, 7, true},
                                        [&](const Request &) { return rows({current, bad}); });
        QCOMPARE(held.issue, Issue::InvalidRecordDate);
        QVERIFY(held.points.isEmpty());
        const auto empty = History::read(Day, {13, 7, true},
                                         [&](const Request &) { return rows({outside, future}); });
        QVERIFY(empty.temperatureDateFiltered);
        QCOMPARE(empty.points.size(), 7);
        for (const auto &day : empty.points)
            QCOMPARE(day.metric.status, Status::Missing);
    }

    void dailyMetricsValidateFieldsWithoutAveraging() {
        for (const auto id : {4, 5, 11, 12, 15}) {
            const auto response = rows({daily(Day, id,
                                              {{QString::fromUtf8(sh_provider_field(id, 2)),
                                                id == 4 ? QJsonValue("50") : QJsonValue(50.0)}})});
            const auto result =
                History::read(Day, {id, 7, true}, [&](const Request &) { return response; });
            QCOMPARE(result.points.last().metric.status, Status::Available);
            QCOMPARE(result.points.last().metric.value, 50);
        }
        const auto one = daily(
            Day, 13, {{"nightlyTemperatureCelsius", 33.0}, {"baselineTemperatureCelsius", 33.5}});
        const auto other = daily(
            Day, 13, {{"nightlyTemperatureCelsius", 34.0}, {"baselineTemperatureCelsius", 33.5}});
        auto result =
            History::read(Day, {13, 7, true}, [&](const Request &) { return rows({one, other}); });
        QCOMPARE(result.points.last().metric.status, Status::Multiple);
        QCOMPARE(result.points.last().metric.value, -1);
        QCOMPARE(result.points.last().metric.readings, QList<qint64>({9950, 10050}));
        result = History::read(Day, {13, 7, true}, [&](const Request &) {
            return rows({daily(Day, 13, {{"nightlyTemperatureCelsius", 33.0}})});
        });
        QCOMPARE(result.points.last().metric.issue, Issue::BaselineUnavailable);
        auto exercise = QJsonObject{
            {"exercise", QJsonObject{{"interval", QJsonObject{{"civilStartTime", civil(Day)}}}}}};
        result =
            History::read(Day, {9, 7, true}, [&](const Request &) { return rows({exercise}); });
        QCOMPARE(result.points.last().metric.value, 1);
        result = History::read(Day, {4, 7, true}, [&](const Request &) {
            return rows({daily(Day, 4, {{"beatsPerMinute", "invalid"}})});
        });
        QVERIFY(result.partial);
        QCOMPARE(result.points.last().metric.status, Status::Held);
    }

    void invalidDatesBodiesAndAccessFailuresAreAtomic() {
        for (const auto payload : {rows({bucket(Day.addDays(1), 0, "1")}, true),
                                   rows({QJsonObject{}}, true), rows({42}, true)}) {
            const auto result =
                History::read(Day, {0, 7, true}, [&](const Request &) { return payload; });
            QVERIFY(result.issue != Issue::None);
            QVERIFY(result.points.isEmpty());
        }
        for (const auto body :
             {QByteArray("[]"), QByteArray("{bad"), QByteArray("{\"rollupDataPoints\":false}"),
              QByteArray(524289, 'x')}) {
            const auto result = History::read(Day, {0, 7, true},
                                              [&](const Request &) { return Response{200, body}; });
            QVERIFY(result.issue != Issue::None);
            QVERIFY(result.points.isEmpty());
        }
        for (int status : {401, 403, 429, 500}) {
            const auto result = History::read(Day, {0, 7, true}, [&](const Request &) {
                return Response{status, "private response"};
            });
            QCOMPARE(result.httpStatus, status);
            QCOMPARE(result.issue, Issue::Http);
            QVERIFY(result.points.isEmpty());
        }
        const auto timed = History::read(
            Day, {0, 7, true}, [](const Request &) { return Response{0, {}, Issue::TimeLimit}; });
        QCOMPARE(timed.issue, Issue::TimeLimit);
    }

    void pageRecordAndByteBudgetsApplyToEntireWindow() {
        int  calls  = 0;
        auto result = History::read(Day, {1, 90, true}, [&](const Request &) {
            ++calls;
            return Response{200, encoded({{"nextPageToken", QString::number(calls)}})};
        });
        QCOMPARE(result.issue, Issue::Incomplete);
        QVERIFY(calls <= 8);
        QJsonArray values;
        for (int i = 0; i < 201; ++i)
            values.append(sleep(Day));
        result = History::read(Day, {2, 90, true}, [&](const Request &) { return rows(values); });
        QCOMPARE(result.issue, Issue::Incomplete);
        int index = 0;
        result    = History::read(Day, {1, 30, true}, [&](const Request &) {
            auto row       = bucket(Day.addDays(-29 + index++ * 14), 1, 70.0);
            row["ignored"] = QString(230000, 'x');
            return rows({row}, true);
        });
        QCOMPARE(result.issue, Issue::Incomplete);
        QVERIFY(result.points.isEmpty());
    }

    void preferencesAreAtomicPrivateAndContainOnlyUiChoices() {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        const auto path  = directory.filePath("config/preferences.json");
        auto       first = Preferences::load(path);
        QVERIFY(first.status.isEmpty());
        QCOMPARE(first.state.widgets, QVariantList({0, 1, 3, 5}));
        Preferences::State state;
        state.appearance = "Dark";
        state.widgets    = {5, 4, 3, 0};
        state.styles     = {0, 0, 1, 1};
        state.stepGoal   = 8000;
        QVERIFY(Preferences::save(path, state));
        const auto saved = Preferences::load(path);
        QVERIFY(saved.status.isEmpty());
        QCOMPARE(saved.state.appearance, state.appearance);
        QCOMPARE(saved.state.widgets, state.widgets);
        QCOMPARE(saved.state.styles, state.styles);
        QCOMPARE(saved.state.stepGoal, state.stepGoal);
        const auto data   = readFile(path);
        const auto object = QJsonDocument::fromJson(data).object();
        QCOMPARE(object.size(), 5);
        QVERIFY(!data.contains("token") && !data.contains("demo") && !data.contains("records"));
        QVERIFY(!(QFile::permissions(path) &
                  (QFileDevice::ReadGroup | QFileDevice::WriteGroup | QFileDevice::ReadOther |
                   QFileDevice::WriteOther)));
        state.widgets = {0, 0, 3, 5};
        QVERIFY(!Preferences::save(path, state));
        QCOMPARE(readFile(path), data);
        QVERIFY(!Preferences::save("relative.json", Preferences::State{}));
    }

    void corruptPreferencesFailClosedWithoutOverwrite() {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        const auto        path = directory.filePath("preferences.json");
        const QJsonObject good{{"schema", 1},
                               {"appearance", "System"},
                               {"widgets", QJsonArray{0, 1, 3, 5}},
                               {"styles", QJsonArray{1, 0, 1, 0}}};
        for (const auto &key : {QString("schema"), QString("appearance"), QString("widgets"),
                                QString("styles"), QString("extra")}) {
            auto object      = good;
            object[key]      = "bad";
            const auto bytes = encoded(object);
            writeFile(path, bytes);
            const auto result = Preferences::load(path);
            QVERIFY(!result.status.isEmpty());
            QCOMPARE(result.state.widgets, Preferences::State{}.widgets);
            QCOMPARE(readFile(path), bytes);
        }
        for (const auto &value : QJsonArray{true, "0", 3.5, QJsonValue(QJsonValue::Null), 99}) {
            auto object       = good;
            object["widgets"] = QJsonArray{value, 1, 3, 5};
            writeFile(path, encoded(object));
            QVERIFY(!Preferences::load(path).status.isEmpty());
        }
        for (const auto &data : {QByteArray("[]"), QByteArray("{bad"), QByteArray(8193, 'x')}) {
            writeFile(path, data);
            const auto result = Preferences::load(path);
            QVERIFY(!result.status.isEmpty());
            QCOMPARE(readFile(path), data);
        }
        writeFile(path, encoded(good));
        QVERIFY(QFile::setPermissions(path, {}));
        QVERIFY(!Preferences::load(path).status.isEmpty());
        QVERIFY(QFile::setPermissions(path, QFileDevice::ReadOwner | QFileDevice::WriteOwner));
        const auto link = directory.filePath("link.json");
        QVERIFY(QFile::link(path, link));
        QVERIFY(!Preferences::load(link).status.isEmpty());
        QVERIFY(!Preferences::save(link, Preferences::State{}));
        const auto broken = directory.filePath("broken.json");
        QVERIFY(QFile::link(directory.filePath("absent"), broken));
        QVERIFY(!Preferences::load(broken).status.isEmpty());
        QVERIFY(!Preferences::load(directory.path()).status.isEmpty());
        QVERIFY(!Preferences::save(directory.path(), Preferences::State{}));
        QVERIFY(!Preferences::save(path + "/child.json", Preferences::State{}));
        const auto folderLink = directory.filePath("folder-link");
        QVERIFY(QFile::link(directory.path(), folderLink));
        QVERIFY(!Preferences::save(folderLink + "/preferences.json", Preferences::State{}));
        Preferences::State state;
        state.appearance = "unknown";
        QVERIFY(!Preferences::valid(state));
        state        = Preferences::State{};
        state.styles = {9, 0, 1, 0};
        QVERIFY(!Preferences::valid(state));
        state         = Preferences::State{};
        state.widgets = {0, 1, 3};
        QVERIFY(!Preferences::valid(state));
    }
};
QTEST_GUILESS_MAIN(HistoryTest)
#include "history_test.moc"
