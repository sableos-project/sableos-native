// SPDX-License-Identifier: Apache-2.0
#include "GoogleHistory.h"
#include "Core.h"
#include <QJsonArray>
#include <QJsonDocument>
#include <QUrlQuery>

namespace GoogleHealth::History {
    namespace {
        QJsonObject civil(QDate day) {
            return {{"date",
                     QJsonObject{{"year", day.year()}, {"month", day.month()}, {"day", day.day()}}},
                    {"time", QJsonObject{}}};
        }

        QDate rowDate(int id, const QJsonObject &row) {
            const auto kind  = sh_provider_kind(id);
            const auto value = kind == 0 ?
                row.value("civilStartTime").toObject() :
                row.value(QString::fromUtf8(sh_provider_field(id, 1))).toObject();
            if (id == 13)
                return providerRecordDate(value.value("date"));
            if (id == 2 || id == 9)
                return providerSessionTime(value.value("interval").toObject(),
                                           id == 2 ? "end" : "start")
                    .date();
            const auto  date = value.value("date").toObject();
            const QDate result(date.value("year").toInt(), date.value("month").toInt(),
                               date.value("day").toInt());
            return result.isValid() && date == civil(result).value("date").toObject() ? result :
                                                                                        QDate{};
        }

        Request window(int id, QDate start, QDate end) {
            auto plan = request(id, end);
            if (!plan.body.isEmpty()) {
                auto body = QJsonDocument::fromJson(plan.body).object();
                body["range"] =
                    QJsonObject{{"start", civil(start)}, {"end", civil(end.addDays(1))}};
                body["pageSize"] = int(start.daysTo(end) + 1);
                plan.body        = QJsonDocument(body).toJson(QJsonDocument::Compact);
            } else {
                QUrlQuery query(plan.url);
                auto      filter = query.queryItemValue("filter");
                filter.replace('"' + end.toString(Qt::ISODate) + '"',
                               '"' + start.toString(Qt::ISODate) + '"');
                query.removeAllQueryItems("filter");
                query.addQueryItem("filter", filter);
                if (sh_provider_kind(id) == 2 && start.daysTo(end) >= 7) {
                    query.removeAllQueryItems("pageSize");
                    query.addQueryItem("pageSize", "90");
                }
                plan.url.setQuery(query);
            }
            return plan;
        }

        HistoryRange failed(QDate end, const HistoryQuery &query, Issue issue, int status = 0) {
            HistoryRange result;
            result.end        = end;
            result.query      = query;
            result.issue      = issue;
            result.httpStatus = status;
            return result;
        }
    }

    bool valid(const HistoryQuery &query) {
        bool metric = false, days = false;
        for (int i = 0; sh_range_option(0, i) >= 0; ++i)
            metric = metric || sh_range_option(0, i) == query.metric;
        for (int i = 0; sh_range_option(1, i) >= 0; ++i)
            days = days || sh_range_option(1, i) == query.days;
        return metric && days;
    }

    QList<Request> plans(QDate end, const HistoryQuery &query) {
        QList<Request> result;
        if (!query.enabled || !valid(query) || !end.isValid())
            return result;
        auto       start = end.addDays(1 - query.days);
        const auto size  = sh_range_chunk_days(query.metric);
        while (start <= end) {
            const auto last = qMin(end, start.addDays(size - 1));
            result.append(window(query.metric, start, last));
            start = last.addDays(1);
        }
        return result;
    }

    HistoryRange read(QDate end, const HistoryQuery &query, const Fetch &fetch) {
        const auto input = plans(end, query);
        if (input.isEmpty())
            return failed(end, query, Issue::InvalidResponse);
        const auto key = sh_provider_kind(query.metric) == 0 ? "rollupDataPoints" : "dataPoints";
        QJsonArray all;
        int        extraPages = 0;
        for (const auto &plan : input) {
            bool       firstPage    = true;
            const auto limitedFetch = [&](const Request &next) {
                if (!firstPage)
                    ++extraPages;
                if (extraPages > 8 - input.size())
                    return Response{0, {}, Issue::Incomplete};
                firstPage = false;
                return fetch(next);
            };
            const auto response = collectPages(plan, limitedFetch, key);
            if (response.status != 200 || response.issue != Issue::None)
                return failed(end, query,
                              response.issue == Issue::None ? Issue::Http : response.issue,
                              response.status);
            const auto rows = QJsonDocument::fromJson(response.body).object().value(key).toArray();
            for (const auto &row : rows)
                all.append(row);
            if (all.size() > 200 ||
                QJsonDocument(QJsonObject{{key, all}}).toJson(QJsonDocument::Compact).size() >
                    512 * 1024)
                return failed(end, query, Issue::Incomplete);
        }
        QMap<QDate, QJsonArray> grouped;
        const auto              start                   = end.addDays(1 - query.days);
        bool                    temperatureDateFiltered = false;
        for (const auto &row : all) {
            if (!row.isObject())
                return failed(end, query, Issue::InvalidResponse);
            const auto day = rowDate(query.metric, row.toObject());
            if (!day.isValid())
                return failed(end, query,
                              query.metric == 13 ? Issue::InvalidRecordDate :
                                                   Issue::WrongRecordDate);
            if (day < start || day > end) {
                if (query.metric != 13)
                    return failed(end, query, Issue::WrongRecordDate);
                temperatureDateFiltered = true;
                continue;
            }
            grouped[day].append(row);
        }
        HistoryRange result;
        result.end                     = end;
        result.query                   = query;
        result.temperatureDateFiltered = temperatureDateFiltered;
        for (auto day = start; day <= end; day = day.addDays(1)) {
            auto metric    = parse(query.metric, day,
                                   {200,
                                    QJsonDocument(QJsonObject{{key, grouped.value(day)}})
                                        .toJson(QJsonDocument::Compact)});
            result.partial = result.partial || metric.status == Status::Held;
            result.points.append({day, metric});
        }
        return result;
    }
}
