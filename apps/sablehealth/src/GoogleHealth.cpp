// SPDX-License-Identifier: Apache-2.0
#include "GoogleHealth.h"
#include "GoogleTransport.h"
#include "GoogleSources.h"
#include "GoogleHistory.h"
#include <QRegularExpression>
#include "Core.h"
#include <QEventLoop>
#include <QElapsedTimer>
#include <QJsonArray>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkProxy>
#include <QNetworkReply>
#include <QTimer>
#include <QTimeZone>
#include <QSet>
#include <QUrlQuery>
#include <limits>
#include <algorithm>

namespace GoogleHealth {
    namespace {
        constexpr qsizetype MaxBody = 512 * 1024;
        const QString       Family  = QStringLiteral("users/me/dataSourceFamilies/all-sources");
        const QString Base = QStringLiteral("https://health.googleapis.com/v4/users/me/dataTypes/");
        struct Spec {
            const char *type;
            const char *group;
            const char *field;
        };
        QMap<int, Spec> specifications() {
            QMap<int, Spec> result;
            for (const auto id : {0, 1, 2, 4, 5, 6, 7, 8, 9, 11, 12, 13, 15})
                result.insert(
                    id,
                    {sh_provider_field(id, 0), sh_provider_field(id, 1), sh_provider_field(id, 2)});
            return result;
        }
        const QMap<int, Spec> Specs = specifications();

        QJsonObject           civil(QDate date) {
            return {
                {"date",
                 QJsonObject{{"year", date.year()}, {"month", date.month()}, {"day", date.day()}}},
                {"time", QJsonObject{}}};
        }

        bool sameDay(const QJsonValue &value, QDate date) {
            return value.toObject().value("date").toObject() ==
                civil(date).value("date").toObject();
        }

        QDateTime civilSessionTime(const QJsonObject &object) {
            const auto date      = object.value("date").toObject();
            const auto timeValue = object.value("time");
            if (!timeValue.isUndefined() && !timeValue.isObject())
                return {};
            const auto time = timeValue.toObject();
            QJsonArray fields{date.value("year"), date.value("month"), date.value("day")};
            for (const auto &value : time)
                fields.append(value);
            for (const auto &value : fields)
                if (!value.isDouble() || value.toDouble() != value.toInt())
                    return {};
            const QDate parsedDate(date.value("year").toInt(), date.value("month").toInt(),
                                   date.value("day").toInt());
            const QTime parsedTime(time.value("hours").toInt(), time.value("minutes").toInt(),
                                   time.value("seconds").toInt());
            if (!parsedDate.isValid() || !parsedTime.isValid())
                return {};
            return {parsedDate, parsedTime, QTimeZone::utc()};
        }

        // Convert instants with the provider's offset, never the phone's timezone.
        QDateTime sessionTime(const QJsonObject &interval, const QString &edge) {
            const auto civilValue =
                interval.value(edge == "start" ? "civilStartTime" : "civilEndTime");
            if (!civilValue.isUndefined())
                return civilSessionTime(civilValue.toObject());
            const auto                      physical = interval.value(edge + "Time").toString();
            const auto                      offset = interval.value(edge + "UtcOffset").toString();
            static const QRegularExpression timestamp(QStringLiteral("(Z|[+-][0-9]{2}:[0-9]{2})$"));
            static const QRegularExpression duration(QStringLiteral("^-?[0-9]{1,5}s$"));
            if (!timestamp.match(physical).hasMatch() || !duration.match(offset).hasMatch())
                return {};
            const int seconds = offset.chopped(1).toInt();
            if (qAbs(seconds) > 64800)
                return {};
            const auto instant = QDateTime::fromString(physical, Qt::ISODateWithMs);
            if (!instant.isValid())
                return {};
            const auto wall = instant.toUTC().addSecs(seconds);
            return {wall.date(), wall.time(), QTimeZone::utc()};
        }

        bool midnight(const QJsonValue &value, QDate date) {
            if (!sameDay(value, date))
                return false;
            const auto time = value.toObject().value("time");
            if (!time.isUndefined() && !time.isObject())
                return false;
            const auto fields = time.toObject();
            for (const auto &field : fields) {
                if (!field.isDouble() || field.toDouble() != 0)
                    return false;
            }
            return true;
        }

        Metric held(Issue issue, Check check, int httpStatus = 0) {
            Metric result{Status::Held, -1, false, issue, httpStatus};
            result.check = check;
            return result;
        }

        Metric normalized(int id, const QJsonValue &value) {
            if (value.isUndefined())
                return {};
            bool         ok       = false;
            const bool   floating = QList<int>{1, 5, 8, 11, 12, 13, 15}.contains(id);
            const double number   = floating ?
                value.toDouble(std::numeric_limits<double>::quiet_NaN()) :
                value.toString().toLongLong(&ok);
            if (!floating && !ok)
                return held(Issue::InvalidResponse, Check::NumericValue);
            const auto parsed = sh_summary_value(id, number);
            return parsed < 0 ? held(Issue::InvalidResponse, Check::NumericValue) :
                                Metric{Status::Available, parsed};
        }

        Metric rollup(int id, QDate date, const QJsonArray &rows) {
            if (rows.isEmpty())
                return {};
            const auto row = rows.first().toObject();
            if (rows.size() != 1)
                return held(Issue::InvalidResponse, Check::WindowCount);
            if (!midnight(row.value("civilStartTime"), date) ||
                !midnight(row.value("civilEndTime"), date.addDays(1)))
                return held(Issue::InvalidResponse, Check::WindowBoundary);
            const auto spec  = Specs.value(id);
            const auto group = row.value(spec.group);
            if (!group.isUndefined() && !group.isObject())
                return held(Issue::InvalidResponse, Check::PayloadObject);
            if (id == 6) {
                const auto levels = group.toObject().value(spec.field);
                if (levels.isUndefined())
                    return {};
                if (!levels.isArray())
                    return held(Issue::InvalidResponse, Check::ActivityLevels);
                qint64        total = 0;
                QSet<QString> seen;
                for (const auto &entry : levels.toArray()) {
                    const auto row   = entry.toObject();
                    const auto level = row.value("activityLevel").toString();
                    const auto count = normalized(6, row.value("activeMinutesSum"));
                    if (count.status != Status::Available || seen.contains(level) ||
                        !QStringList{"LIGHT", "MODERATE", "VIGOROUS"}.contains(level))
                        return held(Issue::InvalidResponse, Check::ActivityLevels);
                    seen.insert(level);
                    if (level != "LIGHT")
                        total += count.value;
                }
                return normalized(6, QString::number(total));
            }
            return normalized(id, group.toObject().value(spec.field));
        }

        Metric sleep(QDate date, const QJsonArray &rows) {
            Metric result;
            bool   found = false;
            for (const auto &row : rows) {
                const auto item = row.toObject().value("sleep").toObject();
                const auto end  = sessionTime(item.value("interval").toObject(), "end");
                if (!end.isValid())
                    return held(Issue::InvalidResponse, Check::SessionTime);
                if (end.date() != date)
                    return held(Issue::InvalidResponse, Check::SessionDay);
                if (!item.value("metadata").toObject().value("mainSleep").toBool())
                    continue;
                if (found)
                    return held(Issue::InvalidResponse, Check::MultiplePrimarySleep);
                found  = true;
                result = normalized(2, item.value("summary").toObject().value("minutesAsleep"));
            }
            return result;
        }

        Metric temperature(const QJsonObject &row) {
            const auto nightly  = row.value("nightlyTemperatureCelsius");
            const auto baseline = row.value("baselineTemperatureCelsius");
            if (!nightly.isDouble())
                return {Status::Held, -1, false, Issue::TemperatureFields};
            // The provider baseline is optional. An absent/null baseline is not zero.
            if (baseline.isUndefined() || baseline.isNull())
                return {Status::Missing, -1, false, Issue::BaselineUnavailable};
            if (!baseline.isDouble())
                return {Status::Held, -1, false, Issue::TemperatureFields};
            auto result = normalized(13, nightly.toDouble() - baseline.toDouble());
            if (result.status == Status::Held)
                result.issue = Issue::TemperatureDifference;
            return result;
        }

        Metric temperatureRecords(QDate date, const QJsonArray &rows) {
            if (rows.isEmpty())
                return {};
            if (rows.size() > 200)
                return {Status::Held, -1, false, Issue::Incomplete};
            Metric       result{Status::Multiple};
            QSet<qint64> distinct;
            for (const auto &entry : rows) {
                if (!entry.isObject())
                    return held(Issue::InvalidResponse, Check::RowObject);
                const auto payload = entry.toObject().value("dailySleepTemperatureDerivations");
                if (!payload.isObject())
                    return held(Issue::InvalidResponse, Check::PayloadObject);
                const auto row = payload.toObject();
                const auto day = providerRecordDate(row.value("date"));
                if (!day.isValid())
                    return held(Issue::InvalidRecordDate, Check::RecordDate);
                // Google may return valid dates outside the requested interval.
                // Never shift a reading or mix dates; ignore known off-day rows.
                if (day != date) {
                    result.temperatureDateFiltered = true;
                    continue;
                }
                const auto value = temperature(row);
                if (value.status == Status::Held)
                    return value;
                ++result.recordCount;
                if (value.status == Status::Missing)
                    ++result.missingBaselines;
                else
                    distinct.insert(value.value);
            }
            if (distinct.isEmpty()) {
                result.status = Status::Missing;
                result.issue  = result.recordCount == 0 ? Issue::NoMatchingRecordDate :
                                                          Issue::BaselineUnavailable;
                return result;
            }
            result.readings = distinct.values();
            std::sort(result.readings.begin(), result.readings.end());
            if (result.recordCount == 1) {
                result.status = Status::Available;
                result.value  = result.readings.first();
                result.readings.clear();
            }
            return result;
        }

        QString stageTotal(const QString &kind, qint64 minutes) {
            auto label          = kind == "REM" ? kind : kind.toLower();
            label[0]            = label[0].toUpper();
            const auto duration = minutes < 60 ?
                QStringLiteral("%1m").arg(minutes) :
                QStringLiteral("%1h %2m").arg(minutes / 60).arg(minutes % 60);
            return label + ' ' + duration;
        }

        Metric daily(int id, QDate date, const QJsonArray &rows) {
            if (id == 13)
                return temperatureRecords(date, rows);
            if (rows.isEmpty())
                return {};
            if (rows.size() != 1)
                return {Status::Held, -1, false, Issue::MultipleDailyRecords};
            const auto spec = Specs.value(id);
            const auto row  = rows.first().toObject().value(spec.group).toObject();
            if (row.value("date").toObject() != civil(date).value("date").toObject())
                return {Status::Held, -1, false, Issue::WrongRecordDate};
            auto result      = normalized(id, row.value(spec.field));
            result.estimated = row.value("estimated").toBool();
            return result;
        }

        Response collect(Request plan, const Fetch &fetch, const char *key) {
            QJsonArray    combined;
            QSet<QString> seen;
            for (int page = 0; page < 8; ++page) {
                auto response = fetch(plan);
                if (response.status != 200 || response.issue != Issue::None)
                    return response;
                if (response.body.size() > MaxBody)
                    return {0, {}, Issue::InvalidResponse, Check::BodyLimit};
                const auto doc    = QJsonDocument::fromJson(response.body);
                const auto object = doc.object();
                const auto rows   = object.value(key);
                const auto next   = object.value("nextPageToken");
                if (!doc.isObject())
                    return {0, {}, Issue::InvalidResponse, Check::JsonObject};
                if (!rows.isUndefined() && !rows.isArray())
                    return {0, {}, Issue::InvalidResponse, Check::RecordArray};
                for (const auto &row : rows.toArray())
                    combined.append(row);
                if (combined.size() > 200 ||
                    QJsonDocument(QJsonObject{{key, combined}})
                            .toJson(QJsonDocument::Compact)
                            .size() > MaxBody)
                    return {0, {}, Issue::Incomplete, Check::PageLimit};
                if (!next.isUndefined() && !next.isString())
                    return {0, {}, Issue::Incomplete, Check::PageToken};
                const auto token = next.toString();
                if (token.isEmpty())
                    return {
                        200,
                        QJsonDocument(QJsonObject{{key, combined}}).toJson(QJsonDocument::Compact)};
                if (token.size() > 2048 || seen.contains(token))
                    return {0, {}, Issue::Incomplete, Check::PageToken};
                seen.insert(token);
                if (plan.body.isEmpty()) {
                    QUrlQuery query(plan.url);
                    query.removeAllQueryItems("pageToken");
                    query.addQueryItem("pageToken", token);
                    plan.url.setQuery(query);
                } else {
                    auto body         = QJsonDocument::fromJson(plan.body).object();
                    body["pageToken"] = token;
                    plan.body         = QJsonDocument(body).toJson(QJsonDocument::Compact);
                }
            }
            return {0, {}, Issue::Incomplete, Check::PageLimit};
        }

        Request historyRequest(int id, QDate date) {
            auto plan = request(id, date);
            if (id == 0) {
                auto body        = QJsonDocument::fromJson(plan.body).object();
                body["range"]    = QJsonObject{{"start", civil(date.addDays(-6))},
                                               {"end", civil(date.addDays(1))}};
                body["pageSize"] = 7;
                plan.body        = QJsonDocument(body).toJson(QJsonDocument::Compact);
            } else {
                QUrlQuery query(plan.url);
                query.removeAllQueryItems("filter");
                query.addQueryItem("filter",
                                   QStringLiteral("daily_resting_heart_rate.date >= \"%1\" AND "
                                                  "daily_resting_heart_rate.date < \"%2\"")
                                       .arg(date.addDays(-6).toString(Qt::ISODate),
                                            date.addDays(1).toString(Qt::ISODate)));
                plan.url.setQuery(query);
            }
            return plan;
        }

        struct HistoryResult {
            QList<qint64> values;
            bool          failed = false;
        };
        HistoryResult historyValues(int id, QDate date, const Response &response) {
            if (response.status != 200 || response.issue != Issue::None)
                return {{}, true};
            const auto key  = id == 0 ? "rollupDataPoints" : "dataPoints";
            const auto rows = QJsonDocument::fromJson(response.body).object().value(key).toArray();
            QMap<QDate, qint64> values;
            for (const auto &row : rows) {
                const auto  value  = id == 0 ?
                    row.toObject().value("civilStartTime").toObject().value("date") :
                    row.toObject().value("dailyRestingHeartRate").toObject().value("date");
                const auto  object = value.toObject();
                const QDate day(object.value("year").toInt(), object.value("month").toInt(),
                                object.value("day").toInt());
                const auto  metric = parse(id, day,
                                           {200,
                                            QJsonDocument(QJsonObject{{key, QJsonArray{row}}})
                                                .toJson(QJsonDocument::Compact)});
                if (!day.isValid() || day < date.addDays(-6) || day > date ||
                    values.contains(day) || metric.status == Status::Held)
                    return {{}, true};
                if (metric.status == Status::Available && metric.value >= 0)
                    values.insert(day, metric.value);
                else if (metric.status == Status::Missing)
                    values.insert(day, MissingHistoryReading);
                else
                    return {{}, true};
            }
            if (std::none_of(values.cbegin(), values.cend(),
                             [](qint64 value) { return value >= 0; }))
                return {};
            QList<qint64> ordered;
            for (int offset = 6; offset >= 0; --offset)
                ordered.append(values.value(date.addDays(-offset), MissingHistoryReading));
            return {ordered, false};
        }
    } // namespace

    Response collectPages(Request plan, const Fetch &fetch, const char *key) {
        auto result = collect(std::move(plan), fetch, key);
        return result.body.size() > MaxBody ? Response{0, {}, Issue::Incomplete, Check::BodyLimit} :
                                              result;
    }

    QDate providerRecordDate(const QJsonValue &value) {
        if (!value.isObject())
            return {};
        const auto  object = value.toObject();
        const QDate day(object.value("year").toInt(), object.value("month").toInt(),
                        object.value("day").toInt());
        if (!day.isValid() || day.year() < 1 || day.year() > 9999 ||
            object != civil(day).value("date").toObject())
            return {};
        return day;
    }

    QDateTime providerSessionTime(const QJsonObject &interval, const QString &edge) {
        return sessionTime(interval, edge);
    }

    SleepTimeline parseSleepTimeline(const QJsonObject &sleep) {
        // A missing/invalid chronology must not become a fabricated timeline from totals.
        constexpr qint64 maxDuration = 48LL * 60 * 60 * 1000;
        constexpr int    maxPeriods  = 2048;
        const auto       instant     = [](const QJsonObject &interval, const QString &edge) {
            const auto                      value = interval.value(edge + "Time").toString();
            static const QRegularExpression zone(QStringLiteral("(Z|[+-][0-9]{2}:[0-9]{2})$"));
            return zone.match(value).hasMatch() ?
                QDateTime::fromString(value, Qt::ISODateWithMs).toUTC() :
                QDateTime{};
        };
        const auto interval = sleep.value("interval").toObject();
        const auto start = instant(interval, "start"), end = instant(interval, "end");
        const auto wallStart = providerSessionTime(interval, "start"),
                   wallEnd   = providerSessionTime(interval, "end");
        const auto length    = start.msecsTo(end);
        const auto stages    = sleep.value("stages").toArray();
        if (!start.isValid() || !end.isValid() || !wallStart.isValid() || !wallEnd.isValid() ||
            length <= 0 || length > maxDuration || stages.isEmpty() || stages.size() > maxPeriods)
            return {};
        const auto label = [](const QDateTime &wall) {
            return wall.toString("yyyy-MM-dd HH:mm:ss");
        };
        SleepTimeline result{length, label(wallStart), label(wallEnd), {}};
        for (const auto &entry : stages) {
            const auto stage = entry.toObject();
            // The stage schema is an interval with direct instant and offset fields.
            const auto a = instant(stage, "start"), b = instant(stage, "end");
            const auto wa     = providerSessionTime(stage, "start"),
                       wb     = providerSessionTime(stage, "end");
            const auto offset = start.msecsTo(a), duration = a.msecsTo(b);
            const auto kind = stage.value("type").toString();
            if (!a.isValid() || !b.isValid() || !wa.isValid() || !wb.isValid() || offset < 0 ||
                duration <= 0 || offset + duration > length || kind.isEmpty())
                return {};
            const auto type =
                QStringList{"AWAKE", "LIGHT", "DEEP", "REM", "ASLEEP", "RESTLESS"}.contains(kind) ?
                kind :
                QStringLiteral("UNKNOWN");
            result.periods.append({type, offset, duration, label(wa), label(wb)});
        }
        std::sort(result.periods.begin(), result.periods.end(),
                  [](const SleepPeriod &a, const SleepPeriod &b) { return a.offset < b.offset; });
        qint64 previousEnd = 0;
        for (const auto &period : result.periods) {
            if (period.offset < previousEnd)
                return {};
            previousEnd = period.offset + period.duration;
        }
        return result;
    }

    void denySummary(Summary &summary, int httpStatus) {
        for (const auto id : Specs.keys())
            summary.metrics[id] = {Status::Denied, -1, false, Issue::Http, httpStatus};
        summary.history.clear();
        summary.descriptions.clear();
        summary.origins.clear();
        summary.sleepRecords.clear();
        summary.sourceRecordCount = summary.unknownOrigins = summary.omittedOrigins =
            summary.omittedSleepRecords                    = 0;
        summary.sourceCategories                           = 0;
        summary.sourceFailures.clear();
        summary.sourceTemperatureDateFiltered = false;
        summary.sourceState                   = SourceState::Denied;
        summary.fetchedAt                     = {};
        summary.range                         = {};
        summary.stageTotals.clear();
        summary.primaryTimeline = {};
    }

    Request request(int id, QDate date) {
        if (!Specs.contains(id) || !date.isValid())
            return {};
        const auto path = Base + QString::fromLatin1(Specs.value(id).type) + "/dataPoints:";
        const int  kind = sh_provider_kind(id);
        if (kind != 0) {
            QUrl      url(path + "reconcile");
            QUrlQuery query;
            query.addQueryItem("dataSourceFamily", Family);
            query.addQueryItem("pageSize", kind == 2 ? "10" : "25");
            auto field = QString::fromLatin1(Specs.value(id).type).replace('-', '_');
            field += kind == 2 ? ".date" :
                id == 2        ? ".interval.civil_end_time" :
                                 ".interval.civil_start_time";
            query.addQueryItem(
                "filter",
                QStringLiteral("%1 >= \"%2\" AND %1 < \"%3\"")
                    .arg(field, date.toString(Qt::ISODate), date.addDays(1).toString(Qt::ISODate)));
            url.setQuery(query);
            return {url, {}};
        }
        const QJsonObject range{{"start", civil(date)}, {"end", civil(date.addDays(1))}};
        const QJsonObject body{
            {"range", range}, {"windowSizeDays", 1}, {"pageSize", 1}, {"dataSourceFamily", Family}};
        return {QUrl(path + "dailyRollUp"), QJsonDocument(body).toJson(QJsonDocument::Compact)};
    }

    QString issueText(const Metric &metric) {
        switch (metric.issue) {
            case Issue::Timeout: return QStringLiteral("Request timed out · Sync again");
            case Issue::TimeLimit: return QStringLiteral("Sync time limit reached · Sync again");
            case Issue::Cancelled: return QStringLiteral("Sync cancelled");
            case Issue::Network: return QStringLiteral("Network request failed · Sync again");
            case Issue::Http:
                if (metric.httpStatus == 429)
                    return QStringLiteral("Google rate limit · Try later");
                return QStringLiteral("Google request failed · HTTP %1").arg(metric.httpStatus);
            case Issue::InvalidResponse: return QStringLiteral("Google response could not be read");
            case Issue::Incomplete: return QStringLiteral("Google results incomplete · Sync again");
            case Issue::MultipleDailyRecords:
                return QStringLiteral("Multiple daily records · selection unresolved");
            case Issue::WrongRecordDate:
                return QStringLiteral("Google record date differs from selected day");
            case Issue::InvalidRecordDate:
                return QStringLiteral("Google record date is missing or invalid");
            case Issue::NoMatchingRecordDate:
                return QStringLiteral("No matching temperature record returned for selected day");
            case Issue::BaselineUnavailable:
                return QStringLiteral("Temperature baseline not provided by Google");
            case Issue::TemperatureFields:
                return QStringLiteral("Temperature fields failed validation");
            case Issue::TemperatureDifference:
                return QStringLiteral("Temperature difference failed validation");
            case Issue::None: return QStringLiteral("Read incomplete · try again later");
        }
        return {};
    }

    QString checkText(Check check) {
        switch (check) {
            case Check::None: return {};
            case Check::BodyLimit: return QStringLiteral("body-limit");
            case Check::JsonObject: return QStringLiteral("json-object");
            case Check::RecordArray: return QStringLiteral("record-array");
            case Check::PageToken: return QStringLiteral("page-token");
            case Check::PageLimit: return QStringLiteral("page-limit");
            case Check::WindowCount: return QStringLiteral("window-count");
            case Check::WindowBoundary: return QStringLiteral("window-boundary");
            case Check::PayloadObject: return QStringLiteral("payload-object");
            case Check::NumericValue: return QStringLiteral("numeric-value");
            case Check::ActivityLevels: return QStringLiteral("activity-levels");
            case Check::SessionTime: return QStringLiteral("session-time");
            case Check::SessionDay: return QStringLiteral("session-day");
            case Check::MultiplePrimarySleep: return QStringLiteral("multiple-primary-sleep");
            case Check::RecordDate: return QStringLiteral("record-date");
            case Check::RowObject: return QStringLiteral("row-object");
            case Check::ConflictingResource: return QStringLiteral("conflicting-resource");
            case Check::SleepInterval: return QStringLiteral("sleep-interval");
            case Check::SleepSummary: return QStringLiteral("sleep-summary");
        }
        return {};
    }

    Metric parse(int id, QDate date, const Response &response) {
        if (response.status == 401 || response.status == 403)
            return {Status::Denied, -1};
        if (response.issue != Issue::None || response.status != 200)
            return held(response.issue != Issue::None ? response.issue :
                            response.status           ? Issue::Http :
                                                        Issue::Network,
                        response.check, response.status);
        if (response.body.size() > MaxBody)
            return held(Issue::InvalidResponse, Check::BodyLimit);
        if (!Specs.contains(id) || !date.isValid())
            return held(Issue::InvalidResponse, Check::RecordDate);
        const auto doc = QJsonDocument::fromJson(response.body);
        if (!doc.isObject())
            return held(Issue::InvalidResponse, Check::JsonObject);
        const auto object = doc.object();
        const auto token  = object.value("nextPageToken");
        if (!token.isUndefined() && (!token.isString() || !token.toString().isEmpty()))
            return held(Issue::InvalidResponse,
                        Check::PageToken); // Never present partial pages as complete.
        const auto key  = sh_provider_kind(id) == 0 ? "rollupDataPoints" : "dataPoints";
        const auto rows = object.value(key);
        if (!rows.isUndefined() && !rows.isArray())
            return held(Issue::InvalidResponse, Check::RecordArray);
        if (id == 2)
            return sleep(date, rows.toArray());
        if (id == 9) {
            for (const auto &row : rows.toArray()) {
                const auto start = sessionTime(
                    row.toObject().value("exercise").toObject().value("interval").toObject(),
                    "start");
                if (!start.isValid())
                    return held(Issue::InvalidResponse, Check::SessionTime);
                if (start.date() != date)
                    return held(Issue::InvalidResponse, Check::SessionDay);
            }
            return rows.toArray().isEmpty() ? Metric{} :
                                              normalized(9, QString::number(rows.toArray().size()));
        }
        return sh_provider_kind(id) == 2 ? daily(id, date, rows.toArray()) :
                                           rollup(id, date, rows.toArray());
    }

    static Summary readData(QDate date, const Fetch &fetch, Sources::Context *context) {
        Summary result{date, {}};
        for (const auto id : Specs.keys()) {
            const auto response =
                collect(request(id, date), fetch,
                        sh_provider_kind(id) == 0 ? "rollupDataPoints" : "dataPoints");
            if (response.status == 401 || response.status == 403) {
                denySummary(result, response.status);
                break;
            }
            auto metric = parse(id, date, response);
            if (hasReadings(metric))
                metric.fetchedAt = QDateTime::currentDateTimeUtc();
            if (metric.status == Status::Held)
                result.incomplete = true;
            result.metrics.insert(id, metric);
            if (context && metric.status == Status::Available && id != 2 &&
                sh_provider_kind(id) > 0) {
                const auto rows =
                    QJsonDocument::fromJson(response.body).object().value("dataPoints").toArray();
                if (id == 13) {
                    // Single accepted row only; provenance still requires an exact
                    // name and payload match against a same-day origin record.
                    for (const auto &row : rows) {
                        const auto payload = row.toObject().value(Specs.value(id).group).toObject();
                        if (providerRecordDate(payload.value("date")) == date)
                            Sources::remember(*context, id, row.toObject());
                    }
                } else if (rows.size() == 1)
                    Sources::remember(*context, id, rows.first().toObject());
            }
            if (id == 2 && result.metrics.value(id).status == Status::Available) {
                const auto rows =
                    QJsonDocument::fromJson(response.body).object().value("dataPoints").toArray();
                for (const auto &row : rows) {
                    const auto item = row.toObject().value("sleep").toObject();
                    if (!item.value("metadata").toObject().value("mainSleep").toBool())
                        continue;
                    if (context)
                        Sources::remember(*context, 2, row.toObject());
                    result.primaryTimeline = parseSleepTimeline(item);
                    QStringList           stages;
                    QSet<QString>         stageTypes;
                    bool                  validStages = true;
                    QMap<QString, qint64> totals;
                    for (const auto &entry :
                         item.value("summary").toObject().value("stagesSummary").toArray()) {
                        const auto stage   = entry.toObject();
                        const auto kind    = stage.value("type").toString();
                        const auto minutes = normalized(2, stage.value("minutes"));
                        if (!QStringList{"AWAKE", "LIGHT", "DEEP", "REM", "ASLEEP", "RESTLESS"}
                                 .contains(kind) ||
                            minutes.status != Status::Available || stageTypes.contains(kind)) {
                            validStages = false;
                            break;
                        }
                        stageTypes.insert(kind);
                        totals.insert(kind, minutes.value);
                        stages.append(stageTotal(kind, minutes.value));
                    }
                    if (validStages && !stages.isEmpty()) {
                        result.descriptions.insert(3, stages.join(QStringLiteral(" · ")));
                        result.stageTotals = totals;
                    }
                    const auto interval = item.value("interval").toObject();
                    const auto start    = sessionTime(interval, "start");
                    const auto end      = sessionTime(interval, "end");
                    if (start.isValid() && end.isValid())
                        result.descriptions.insert(10,
                                                   start.time().toString("HH:mm") + " – " +
                                                       end.time().toString("HH:mm"));
                }
            }
        }
        for (const auto &metric : result.metrics) {
            if (hasReadings(metric)) {
                result.fetchedAt = QDateTime::currentDateTimeUtc();
                break;
            }
        }
        return result;
    }

    Summary read(QDate date, const Fetch &fetch) {
        return readData(date, fetch, nullptr);
    }

    bool hasReadings(const Metric &metric) {
        return metric.status == Status::Available ||
            (metric.status == Status::Multiple && !metric.readings.isEmpty());
    }

    bool validToken(const QByteArray &token) {
        if (token.isEmpty() || token.size() > 4096)
            return false;
        return std::all_of(token.begin(), token.end(), [](char ch) {
            return (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') ||
                (ch >= '0' && ch <= '9') || ch == '-' || ch == '_' || ch == '.' || ch == '~' ||
                ch == '+' || ch == '/' || ch == '=';
        });
    }

    Summary fetchSession(QDate date, const QByteArray &token) {
        return fetchSession(date, token, std::function<bool()>{});
    }

    Summary fetchSession(QDate date, const QByteArray &token,
                         const std::function<bool()> &cancelled) {
        QNetworkAccessManager manager;
        manager.setProxy(QNetworkProxy::NoProxy);
        return fetchSession(date, token, manager, cancelled);
    }

    Summary fetchSession(QDate date, const QByteArray &token, QNetworkAccessManager &manager,
                         const std::function<bool()> &cancelled) {
        return fetchSession(date, token, manager, cancelled, {});
    }

    Summary fetchSession(QDate date, const QByteArray &token, QNetworkAccessManager &manager,
                         const std::function<bool()> &cancelled, ReadLimits limits,
                         HistoryQuery query, const Progress &progress, QDate rangeEnd) {
        if (!validToken(token) || !date.isValid() || limits.requestMs < 1 ||
            limits.requestMs > ReadLimits::MaxRequestMs || limits.totalMs < 1 ||
            limits.totalMs > ReadLimits::MaxTotalMs || (query.enabled && !History::valid(query)))
            return {};
        Transport transport(manager, token, cancelled, limits);
        // Daily data and the two overview histories start first. Keep a distinct
        // phase ceiling so slow daily calls cannot consume the origin/history budget.
        transport.beginPhase(65000);
        QList<Request> plans;
        for (const auto id : Specs.keys())
            plans.append(request(id, date));
        plans.append(historyRequest(0, date));
        plans.append(historyRequest(4, date));
        transport.preload(plans);
        const auto       fetch = [&](const Request &plan) { return transport.fetch(plan); };
        Sources::Context context;
        auto             result = readData(date, fetch, &context);
        for (const auto id : {0, 4}) {
            const auto response = collect(historyRequest(id, date), fetch,
                                          id == 0 ? "rollupDataPoints" : "dataPoints");
            if (response.status == 401 || response.status == 403) {
                denySummary(result, response.status);
                break;
            }
            const auto history = historyValues(id, date, response);
            if (history.values.size() == 7)
                result.history.insert(id == 0 ? 0 : 1, history.values);
            else if (history.failed) {
                result.incompleteHistory.insert(id == 0 ? 0 : 1);
                result.incomplete = true;
            }
        }
        const auto denied = [&] {
            return std::any_of(
                result.metrics.cbegin(), result.metrics.cend(),
                [](const Metric &metric) { return metric.status == Status::Denied; });
        };
        result.sourceExpected = Sources::plans(date).size();
        if (!denied()) {
            if (progress && (!cancelled || !cancelled())) {
                auto dailySnapshot        = result;
                dailySnapshot.provisional = true;
                dailySnapshot.elapsedMs   = transport.elapsedMs();
                progress(dailySnapshot);
            }
            transport.beginPhase(45000);
            transport.preload(Sources::plans(date).values());
            Sources::read(result, context, fetch);
            if (result.sourceState == SourceState::Denied)
                denySummary(result, result.sourceHttpStatus);
            result.incomplete = result.incomplete || result.sourceState == SourceState::Partial;
        }
        if (query.enabled && !denied()) {
            transport.beginPhase(40000);
            const auto end = rangeEnd.isValid() ? rangeEnd : date;
            transport.preload(History::plans(end, query));
            result.range = History::read(end, query, fetch);
            if (result.range.httpStatus == 401 || result.range.httpStatus == 403)
                denySummary(result, result.range.httpStatus);
            result.incomplete =
                result.incomplete || result.range.partial || result.range.issue != Issue::None;
        }
        result.elapsedMs    = transport.elapsedMs();
        result.requestCount = transport.requestCount();
        return result;
    }
    Summary fetchSession(QDate date, const QByteArray &token,
                         const std::function<bool()> &cancelled, HistoryQuery query,
                         const Progress &progress, QDate rangeEnd) {
        QNetworkAccessManager manager;
        manager.setProxy(QNetworkProxy::NoProxy);
        return fetchSession(date, token, manager, cancelled, {}, query, progress, rangeEnd);
    }
} // namespace GoogleHealth
