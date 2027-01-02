// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <QByteArray>
#include <QDate>
#include <QDateTime>
#include <QJsonObject>
#include <QMap>
#include <QSet>
#include <QList>
#include <QString>
#include <QUrl>
#include <functional>

class QNetworkAccessManager;

namespace GoogleHealth {
    enum class Status {
        Missing,
        Available,
        Held,
        Denied,
        Multiple
    };
    enum class Issue {
        None,
        Timeout,
        TimeLimit,
        Cancelled,
        Network,
        Http,
        InvalidResponse,
        Incomplete,
        MultipleDailyRecords,
        WrongRecordDate,
        BaselineUnavailable,
        TemperatureFields,
        TemperatureDifference,
        InvalidRecordDate,
        NoMatchingRecordDate
    };
    // Fixed, non-value validation checkpoints. No response text or resource IDs.
    enum class Check {
        None,
        BodyLimit,
        JsonObject,
        RecordArray,
        PageToken,
        PageLimit,
        WindowCount,
        WindowBoundary,
        PayloadObject,
        NumericValue,
        ActivityLevels,
        SessionTime,
        SessionDay,
        MultiplePrimarySleep,
        RecordDate,
        RowObject,
        ConflictingResource,
        SleepInterval,
        SleepSummary
    };
    struct Failure {
        Issue issue      = Issue::None;
        int   httpStatus = 0;
        Check check      = Check::None;
    };
    struct Metric {
        Status    status     = Status::Missing;
        qint64    value      = -1;
        bool      estimated  = false;
        Issue     issue      = Issue::None;
        int       httpStatus = 0;
        bool      stale      = false;
        QDateTime fetchedAt;
        QList<qint64>
                readings; // Distinct normalized temperature variations, never a combined baseline.
        int     recordCount      = 0;
        int     missingBaselines = 0;
        QString origin; // Only an exact record-name/content match may attribute this value.
        Check   check                   = Check::None;
        bool    temperatureDateFiltered = false;
    };
    enum class SourceState {
        NotRead,
        Complete,
        Partial,
        Denied
    };
    struct OriginGroup {
        QString   label;
        QSet<int> categories;
        int       records = 0;
    };
    // Physical elapsed time determines graph geometry; provider civil time labels the periods.
    struct SleepPeriod {
        QString type;
        qint64  offset   = 0;
        qint64  duration = 0;
        QString start;
        QString end;
    };
    struct SleepTimeline {
        qint64             duration = 0; // milliseconds
        QString            start;
        QString            end;
        QList<SleepPeriod> periods;
    };
    struct SleepRecord {
        QString       origin;
        QString       schedule;
        qint64        minutes  = -1;
        bool          selected = false;
        SleepTimeline timeline;
    };
    struct HistoryQuery {
        int  metric  = 0;
        int  days    = 7;
        bool enabled = false;
    };
    inline bool operator==(const HistoryQuery &a, const HistoryQuery &b) {
        return a.metric == b.metric && a.days == b.days && a.enabled == b.enabled;
    }
    struct HistoryPoint {
        QDate  day;
        Metric metric;
    };
    struct HistoryRange {
        HistoryQuery        query;
        QDate               end;
        QList<HistoryPoint> points;
        Issue               issue                   = Issue::None;
        int                 httpStatus              = 0;
        bool                partial                 = false;
        bool                stale                   = false;
        bool                temperatureDateFiltered = false;
    };
    // Reserved only for an absent day in a seven-day nonnegative overview.
    inline constexpr qint64 MissingHistoryReading = -1;
    struct Summary {
        QDate              date;
        QMap<int, Metric>  metrics;
        QMap<int, QString> descriptions;
        QMap<int, QList<qint64>>
            history; // Seven dated positions, oldest first; absent days use MissingHistoryReading.
        QDateTime             fetchedAt;
        qint64                elapsedMs    = 0;
        int                   requestCount = 0;
        bool                  incomplete   = false;
        QSet<int>             incompleteHistory;
        QSet<int>             staleHistory;
        SourceState           sourceState = SourceState::NotRead;
        QList<OriginGroup>    origins;
        QList<SleepRecord>    sleepRecords;
        int                   sourceCategories    = 0;
        int                   sourceRecordCount   = 0;
        int                   unknownOrigins      = 0;
        int                   omittedOrigins      = 0;
        int                   omittedSleepRecords = 0;
        HistoryRange          range;
        QMap<QString, qint64> stageTotals;
        SleepTimeline         primaryTimeline;
        bool  provisional      = false; // Daily snapshot published while secondary reads continue.
        int   sourceExpected   = 0;
        Issue sourceIssue      = Issue::None;
        int   sourceHttpStatus = 0;
        QMap<int, Failure> sourceFailures; // Fixed diagnostic status only.
        bool               sourceTemperatureDateFiltered = false;
    };
    struct Request {
        QUrl       url;
        QByteArray body; // Empty means GET; nonempty is the documented read-only dailyRollUp POST.
    };
    struct Response {
        int        status = 0;
        QByteArray body;
        Issue      issue = Issue::None;
        Check      check = Check::None;
    };
    struct ReadLimits {
        static constexpr int MaxRequestMs = 12000;
        static constexpr int MaxTotalMs   = 150000;
        int                  requestMs    = MaxRequestMs;
        int                  totalMs      = MaxTotalMs;
    };
    using Progress = std::function<void(const Summary &)>;
    using Fetch    = std::function<Response(const Request &)>;
    Request       request(int id, QDate date);
    Metric        parse(int id, QDate date, const Response &response);
    Summary       read(QDate date, const Fetch &fetch);
    Summary       fetchSession(QDate date, const QByteArray &token);
    Summary       fetchSession(QDate date, const QByteArray &token,
                               const std::function<bool()> &cancelled);
    Summary       fetchSession(QDate date, const QByteArray &token, QNetworkAccessManager &manager,
                               const std::function<bool()> &cancelled = {});
    Summary       fetchSession(QDate date, const QByteArray &token, QNetworkAccessManager &manager,
                               const std::function<bool()> &cancelled, ReadLimits limits,
                               HistoryQuery query = {}, const Progress &progress = {},
                               QDate rangeEnd = {});
    Summary       fetchSession(QDate date, const QByteArray &token,
                               const std::function<bool()> &cancelled, HistoryQuery query,
                               const Progress &progress = {}, QDate rangeEnd = {});
    QString       issueText(const Metric &metric);
    QString       checkText(Check check);
    bool          hasReadings(const Metric &metric);
    bool          validToken(const QByteArray &token);
    Response      collectPages(Request plan, const Fetch &fetch, const char *key);
    SleepTimeline parseSleepTimeline(const QJsonObject &sleep);
    QDate         providerRecordDate(const QJsonValue &value);
    QDateTime     providerSessionTime(const QJsonObject &interval, const QString &edge);
}
