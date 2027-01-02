// SPDX-License-Identifier: Apache-2.0
#include "GoogleSources.h"
#include "Core.h"
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QUrlQuery>
#include <algorithm>

namespace GoogleHealth::Sources {
    namespace {
        QString field(int id) {
            return QString::fromUtf8(sh_provider_field(id, 1));
        }

        QString recordName(const QJsonValue &value, int id) {
            if (!value.isString() || value.toString().size() > 300)
                return {};
            const auto                      name = value.toString();
            static const QRegularExpression resource(
                QStringLiteral("^users/[A-Za-z0-9-]{1,63}/dataTypes/[a-z-]{1,64}/dataPoints/"
                               "[A-Za-z0-9_-]{1,128}$"));
            return resource.match(name).hasMatch() &&
                    name.split('/').value(3) == QString::fromUtf8(sh_provider_field(id, 0)) ?
                name :
                QString{};
        }

        struct Origin {
            QString label;
            bool    known = false;
        };
        Origin origin(const QJsonObject &row) {
            const auto source   = row.value("dataSource").toObject();
            const auto platform = source.value("platform").toString();
            int        index    = -1;
            for (int i = 0; i < 8; ++i)
                if (platform == QString::fromUtf8(sh_source_text(i, 0)))
                    index = i;
            Origin     result{QString::fromUtf8(sh_source_text(index, 1)), index >= 0};
            const auto name = source.value("device").toObject().value("displayName");
            static const QRegularExpression controls(QStringLiteral("[\\p{C}]"));
            if (name.isString() && !name.toString().trimmed().isEmpty() &&
                name.toString().size() <= sh_source_limit(0) &&
                !controls.match(name.toString()).hasMatch())
                result.label += QStringLiteral(" · ") + name.toString().trimmed();
            return result;
        }

        Check dayCheck(const QJsonObject &value, int id, QDate date) {
            if (id == 2 || id == 9) {
                const auto time = providerSessionTime(value.value("interval").toObject(),
                                                      id == 2 ? "end" : "start");
                if (!time.isValid())
                    return Check::SessionTime;
                return time.date() == date ? Check::None : Check::SessionDay;
            }
            return value.value("date").toObject() ==
                    QJsonObject{
                        {"year", date.year()}, {"month", date.month()}, {"day", date.day()}} ?
                Check::None :
                Check::RecordDate;
        }

        Check sleepRecord(const QJsonObject &value, const QString &label, bool selected,
                          SleepRecord &result) {
            const auto interval = value.value("interval").toObject();
            const auto start    = providerSessionTime(interval, "start");
            const auto end      = providerSessionTime(interval, "end");
            const auto timeline = parseSleepTimeline(value);
            if (!start.isValid() || !end.isValid())
                return Check::SessionTime;
            if (timeline.duration == 0 && (end <= start || start.secsTo(end) > 48 * 60 * 60))
                return Check::SleepInterval;
            result = {label, start.time().toString("HH:mm") + " – " + end.time().toString("HH:mm"),
                      -1, selected};
            result.timeline    = timeline;
            const auto summary = value.value("summary");
            if (summary.isUndefined())
                return Check::None;
            if (!summary.isObject())
                return Check::SleepSummary;
            const auto minutes = summary.toObject().value("minutesAsleep");
            if (minutes.isUndefined())
                return Check::None;
            bool       ok    = false;
            const auto count = minutes.isString() ? minutes.toString().toLongLong(&ok) : -1;
            result.minutes   = sh_summary_value(2, double(count));
            return ok && result.minutes >= 0 ? Check::None : Check::SleepSummary;
        }

        struct Category {
            QList<Origin>      origins;
            QList<SleepRecord> sleep;
            QString            selectedOrigin;
            bool               temperatureDateFiltered = false;
        };

        Check decode(int id, QDate date, const Response &response, const QJsonObject &selected,
                     Category &result) {
            const auto doc   = QJsonDocument::fromJson(response.body);
            const auto array = doc.object().value("dataPoints");
            if (!doc.isObject())
                return Check::JsonObject;
            if (!array.isUndefined() && !array.isArray())
                return Check::RecordArray;
            QMap<QString, QJsonObject> seen;
            for (const auto &entry : array.toArray()) {
                if (!entry.isObject())
                    return Check::RowObject;
                const auto row   = entry.toObject();
                const auto value = row.value(field(id));
                if (!value.isObject())
                    return Check::PayloadObject;
                const auto temperatureDay =
                    id == 13 ? providerRecordDate(value.toObject().value("date")) : QDate{};
                if (id == 13) {
                    if (!temperatureDay.isValid())
                        return Check::RecordDate;
                } else {
                    const auto day = dayCheck(value.toObject(), id, date);
                    if (day != Check::None)
                        return day;
                }
                const auto name = recordName(row.value("name"), id);
                if (!name.isEmpty() && seen.contains(name)) {
                    if (seen.value(name) != row)
                        return Check::ConflictingResource;
                    continue;
                }
                if (!name.isEmpty())
                    seen.insert(name, row);
                // Check resource conflicts before excluding valid out-of-window rows.
                if (id == 13 && temperatureDay != date) {
                    result.temperatureDateFiltered = true;
                    continue;
                }
                const auto source = origin(row);
                const bool linked = !name.isEmpty() &&
                    name == selected.value("dataPointName").toString() &&
                    value == selected.value(field(id));
                result.origins.append(source);
                if (linked)
                    result.selectedOrigin = source.label;
                if (id == 2) {
                    SleepRecord record;
                    const auto  check = sleepRecord(value.toObject(), source.label, linked, record);
                    if (check != Check::None)
                        return check;
                    result.sleep.append(record);
                }
            }
            return Check::None;
        }

        void commitCategory(Summary &summary, QMap<QString, OriginGroup> &groups, int id,
                            const Category &category) {
            ++summary.sourceCategories;
            if (id == 13)
                summary.sourceTemperatureDateFiltered = category.temperatureDateFiltered;
            for (const auto &source : category.origins) {
                auto &group = groups[source.label];
                group.label = source.label;
                group.categories.insert(id);
                ++group.records;
                ++summary.sourceRecordCount;
                if (!source.known)
                    ++summary.unknownOrigins;
            }
            summary.sleepRecords.append(category.sleep);
            if (!category.selectedOrigin.isEmpty() && hasReadings(summary.metrics.value(id)))
                summary.metrics[id].origin = category.selectedOrigin;
        }
    }

    QMap<int, Request> plans(QDate date) {
        QMap<int, Request> result;
        for (int id = 0; id < sh_widget_count(); ++id) {
            auto       plan = request(id, date);
            const auto path = plan.url.path();
            if (!plan.body.isEmpty() || !path.endsWith(":reconcile"))
                continue;
            plan.url.setPath(path.chopped(10));
            QUrlQuery query(plan.url);
            // Sleep listing cannot be family-filtered. The default read scope is all sources.
            query.removeAllQueryItems("dataSourceFamily");
            plan.url.setQuery(query);
            result.insert(id, plan);
        }
        return result;
    }

    void remember(Context &context, int id, const QJsonObject &reconciled) {
        if (!recordName(reconciled.value("dataPointName"), id).isEmpty())
            context.selected.insert(id, reconciled);
    }

    void read(Summary &summary, const Context &context, const Fetch &fetch) {
        summary.sourceState = SourceState::Complete;
        summary.sourceFailures.clear();
        summary.sourceTemperatureDateFiltered = false;
        QMap<QString, OriginGroup> groups;
        const auto                 reads = plans(summary.date);
        summary.sourceExpected           = reads.size();
        for (auto it = reads.cbegin(); it != reads.cend(); ++it) {
            const auto response = collectPages(it.value(), fetch, "dataPoints");
            if (response.status == 401 || response.status == 403) {
                summary.sourceState      = SourceState::Denied;
                summary.sourceHttpStatus = response.status;
                return;
            }
            Category   category;
            const bool responseReady = response.status == 200 && response.issue == Issue::None;
            const auto check = responseReady ? decode(it.key(), summary.date, response,
                                                      context.selected.value(it.key()), category) :
                                               response.check;
            if (!responseReady || check != Check::None) {
                summary.sourceState = SourceState::Partial;
                const auto issue    = response.issue != Issue::None ? response.issue :
                    response.status != 200                          ? Issue::Http :
                    it.key() == 13 && check == Check::RecordDate    ? Issue::InvalidRecordDate :
                                                                      Issue::InvalidResponse;
                const int  status   = response.status != 200 ? response.status : 0;
                summary.sourceFailures.insert(it.key(), {issue, status, check});
                if (summary.sourceIssue == Issue::None) {
                    summary.sourceIssue      = issue;
                    summary.sourceHttpStatus = status;
                }
                continue;
            }
            commitCategory(summary, groups, it.key(), category);
        }
        summary.omittedOrigins = qMax(0, int(groups.size()) - sh_source_limit(1));
        summary.origins        = groups.values().mid(0, sh_source_limit(1));
        std::stable_sort(summary.sleepRecords.begin(), summary.sleepRecords.end(),
                         [](const SleepRecord &a, const SleepRecord &b) {
                             if (a.selected != b.selected)
                                 return a.selected;
                             return a.origin == b.origin ? a.schedule < b.schedule :
                                                           a.origin < b.origin;
                         });
        summary.omittedSleepRecords =
            qMax(0, int(summary.sleepRecords.size()) - sh_source_limit(2));
        summary.sleepRecords = summary.sleepRecords.mid(0, sh_source_limit(2));
    }
}
