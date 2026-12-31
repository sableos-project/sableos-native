// SPDX-License-Identifier: Apache-2.0
#include "HealthModel.h"
#include <QCoreApplication>
#include "Core.h"
#include "HealthFormat.h"
#include "GoogleHistory.h"
#include <QDir>
#include <QFileInfo>
#include <QStandardPaths>
#include <QPromise>
#include <QDebug>
#include <utility>
#include <algorithm>
#include <QtConcurrent/QtConcurrentRun>

namespace {
    GoogleHealth::Summary pendingSummary;

    void retainPrevious(const GoogleHealth::Summary &previous, GoogleHealth::Summary &next) {
        if (previous.date != next.date)
            return;
        for (auto it = next.metrics.begin(); it != next.metrics.end(); ++it) {
            const auto old = previous.metrics.value(it.key());
            if (it->status != GoogleHealth::Status::Held || !GoogleHealth::hasReadings(old))
                continue;
            auto retained                    = old;
            retained.stale                   = true;
            retained.issue                   = it->issue;
            retained.httpStatus              = it->httpStatus;
            retained.check                   = it->check;
            retained.temperatureDateFiltered = false;
            it.value()                       = retained;
            if (it.key() == 2) {
                next.stageTotals     = previous.stageTotals;
                next.primaryTimeline = previous.primaryTimeline;
                for (const auto id : {3, 10})
                    if (previous.descriptions.contains(id))
                        next.descriptions.insert(id, previous.descriptions.value(id));
            }
        }
        if (next.range.query == previous.range.query && next.range.end == previous.range.end &&
            next.range.issue != GoogleHealth::Issue::None && !previous.range.points.isEmpty()) {
            const auto issue      = next.range.issue;
            const auto status     = next.range.httpStatus;
            next.range            = previous.range;
            next.range.stale      = true;
            next.range.issue      = issue;
            next.range.httpStatus = status;
        }
        if (!next.fetchedAt.isValid())
            next.fetchedAt = previous.fetchedAt;
        for (const auto series : next.incompleteHistory) {
            if (previous.history.contains(series)) {
                next.history.insert(series, previous.history.value(series));
                next.staleHistory.insert(series);
            }
        }
    }

    QString readingDetail(const GoogleHealth::Metric &metric) {
        const auto issue = GoogleHealth::issueText(metric);
        auto       text  = metric.stale ?
            QStringLiteral("Previous reading · %1 · %2")
                .arg(metric.fetchedAt.toLocalTime().toString("HH:mm"), issue) :
            issue;
        if (metric.stale && !metric.origin.isEmpty())
            text += QStringLiteral(" · ") + metric.origin;
        return text;
    }

    QString multipleDetail(const GoogleHealth::Metric &metric) {
        auto text = QStringLiteral("Google Health · %1 daily records · sources not identified")
                        .arg(metric.recordCount);
        if (metric.missingBaselines)
            text += QStringLiteral(" · %1 without baseline").arg(metric.missingBaselines);
        if (metric.stale)
            text += QStringLiteral(" · ") + readingDetail(metric);
        return text;
    }
}

HealthModel::HealthModel(QObject *parent)
    : HealthModel(new NativeAccount, {}, parent) {
    m_account->setParent(this);
    if (!m_stagedLive && !sessionActive() &&
        !QCoreApplication::instance()->property("sablehealthSmoke").toBool() &&
        !QStandardPaths::isTestModeEnabled())
        QTimer::singleShot(0, m_account, &NativeAccount::restore);
}

HealthModel::HealthModel(NativeAccount *account, Reader reader, QObject *parent)
    : QObject(parent)
    , m_summary(std::exchange(pendingSummary, {}))
    , m_account(account)
    , m_fetch(std::move(reader)) {
    m_stagedLive = QCoreApplication::instance()->property("sablehealthStagedLive").toBool();
    m_account->setPreserveSavedConnection(m_stagedLive);
    const auto settings = Preferences::load(m_preferencesFile);
    m_preferences       = settings.state;
    m_preferencesStatus = settings.status;
    m_widgets           = m_preferences.widgets;
    if (m_summary.range.query.enabled && GoogleHealth::History::valid(m_summary.range.query))
        m_query = m_summary.range.query;
    notifyData();
    connect(this, &HealthModel::sessionChanged, this, &HealthModel::statusChanged);
    connect(this, &HealthModel::dataChanged, this, &HealthModel::stepProgressChanged);
    connect(this, &HealthModel::preferencesChanged, this, &HealthModel::stepProgressChanged);
    m_refreshTimer.setInterval(30 * 60 * 1000);
    connect(&m_refreshTimer, &QTimer::timeout, this, &HealthModel::refresh);
    m_progressTimer.setInterval(1000);
    // A progress tick changes a caption, not every graph, model and delegate.
    connect(&m_progressTimer, &QTimer::timeout, this, &HealthModel::statusChanged);
    connect(m_account, &NativeAccount::authorized, this, [this] {
        if (!readEnabled()) {
            m_status = QStringLiteral("Saved account ready · Start sync in Sources");
            qInfo("SH_N5_STAGE_ACCOUNT_READY");
            emit sessionChanged();
            return;
        }
        m_refreshTimer.start();
        requestRead();
    });
    connect(m_account, &NativeAccount::stateChanged, this, [this](const QString &message) {
        if (m_account->connected()) {
            m_status = message;
            emit sessionChanged();
            return;
        }
        ++m_generation;
        m_cancel->store(true);
        m_readQueued = false;
        clearRecords();
        m_status = message;
        m_refreshTimer.stop();
        m_progressTimer.stop();
        emit sessionChanged();
    });
    connect(&m_reader, &QFutureWatcher<GoogleHealth::Summary>::resultReadyAt, this,
            [this](int index) {
                if (m_readGeneration != m_generation || !connected())
                    return;
                const auto snapshot = m_reader.resultAt(index);
                if (snapshot.provisional)
                    publishDaily(snapshot);
            });
    connect(&m_reader, &QFutureWatcher<GoogleHealth::Summary>::finished, this,
            &HealthModel::finishRead);
}

void HealthModel::notifyData() {
    m_metricRows.clear();
    for (int id = 0; id < sh_widget_count(); ++id)
        m_metricRows.append(metric(id));
    emit dataChanged();
}

void HealthModel::clearRecords() {
    const bool hadData = sessionActive() || !m_summary.metrics.isEmpty();
    m_dayCache.clear();
    m_readBaseline = {};
    m_summary      = {};
    m_syncSummary.clear();
    if (hadData)
        notifyData();
}

QString HealthModel::syncCaption(const GoogleHealth::Summary &summary) const {
    const auto filtered = summary.metrics.value(13).temperatureDateFiltered ||
        summary.sourceTemperatureDateFiltered || summary.range.temperatureDateFiltered;
    auto text = summary.incomplete ? QStringLiteral("Partial sync") : QStringLiteral("Synced");
    if (filtered)
        text += QStringLiteral(" · date-filtered");
    return text + QStringLiteral(" · %1s").arg(summary.elapsedMs / 1000);
}

void HealthModel::publishDaily(const GoogleHealth::Summary &snapshot) {
    if (snapshot.date != selectedDate() || m_cancel->load())
        return;
    auto next = snapshot;
    retainPrevious(m_readBaseline, next);
    if (m_readBaseline.range.end == rangeEnd() && m_readBaseline.range.query == m_query) {
        next.range       = m_readBaseline.range;
        next.range.stale = true;
    }
    m_summary = std::move(next);
    if (m_stagedLive)
        qInfo("SH_N5_STAGE_PROVISIONAL_PUBLISH");
    notifyData();
    emit sessionChanged();
}

void HealthModel::retainSnapshot() {
    const auto today = QDate::currentDate();
    for (auto it = m_dayCache.begin(); it != m_dayCache.end();)
        if (it.key() != today && it.key() != today.addDays(-1))
            it = m_dayCache.erase(it);
        else
            ++it;
    if (m_summary.date == today || m_summary.date == today.addDays(-1))
        m_dayCache.insert(m_summary.date, m_summary);
}

void HealthModel::finishRead() {
    m_reading = false;
    m_progressTimer.stop();
    if (m_readGeneration != m_generation || !connected()) {
        m_readBaseline = {};
        emit sessionChanged();
        if (m_readQueued)
            requestRead();
        return;
    }
    const auto future = m_reader.future();
    if (future.resultCount() == 0) {
        m_status       = QStringLiteral("Google Health read did not complete");
        m_readBaseline = {};
        emit sessionChanged();
        return;
    }
    auto next = future.resultAt(future.resultCount() - 1);
    if (next.date != m_readDate || next.date != selectedDate() || next.provisional) {
        m_readBaseline = {};
        m_status       = QStringLiteral("Google Health read did not return the selected date");
        if (m_readDate != selectedDate()) {
            m_summary = {};
            m_syncSummary.clear();
            notifyData();
            emit recordDayChanged();
            requestRead();
        }
        emit sessionChanged();
        return;
    }
    for (const auto &metric : next.metrics) {
        if (metric.status == GoogleHealth::Status::Denied) {
            if (metric.httpStatus == 401 && m_account->remembered() && !m_retriedAccess) {
                m_retriedAccess = true;
                ++m_generation;
                m_cancel->store(true);
                clearRecords();
                m_account->refreshAccess();
                emit sessionChanged();
                return;
            }
            m_status = QStringLiteral("Access changed · Connect again");
            clearRecords();
            m_account->disconnectAccount(m_status);
            emit sessionChanged();
            return;
        }
        next.incomplete = next.incomplete || metric.status == GoogleHealth::Status::Held;
    }
    m_retriedAccess = false;
    retainPrevious(m_readBaseline, next);
    m_readBaseline = {};
    m_syncSummary  = syncCaption(next);
    m_summary      = std::move(next);
    retainSnapshot();
    m_status.clear();
    if (m_stagedLive)
        qInfo("SH_N5_STAGE_FINAL_PUBLISH");
    notifyData();
    emit sessionChanged();
    if (m_stagedLive)
        qInfo("SH_N5_STAGE_READ_COMPLETE");
    if (qEnvironmentVariableIntValue("SABLEHEALTH_SYNC_DIAGNOSTICS") == 1) {
        qInfo().noquote() << "SH_SYNC_DIAGNOSTICS_BEGIN";
        qInfo().noquote() << syncCoverage();
        const auto issues = syncIssues();
        qInfo().noquote() << (issues.isEmpty() ? QStringLiteral("No reported validation failures") :
                                                 issues);
        qInfo().noquote() << "SH_SYNC_DIAGNOSTICS_END";
    }
    if (m_readQueued)
        requestRead();
}

HealthModel::~HealthModel() {
    m_cancel->store(true);
    QObject::disconnect(m_account, nullptr, this, nullptr);
    m_account->endSession();
}

bool HealthModel::busy() const {
    return m_reading || m_account->pending();
}
bool HealthModel::connected() const {
    return m_account->connected();
}

void HealthModel::connectGoogle(const QUrl &file) {
    if (m_stagedLive)
        return;
    m_retriedAccess = false;
    clearSession();
    m_account->authorize(file);
}

QString HealthModel::defaultGoogleClientPath() const {
    return QDir(QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation))
        .filePath(QStringLiteral("SableHealth/google-health-desktop.json"));
}

bool HealthModel::clientAvailable() const {
    return QFileInfo(defaultGoogleClientPath()).isFile();
}

void HealthModel::connectGooglePath(const QString &path) {
    connectGoogle(QDir::isAbsolutePath(path) && QFileInfo(path).isFile() ?
                      QUrl::fromLocalFile(path) :
                      QUrl{});
}

void HealthModel::reconnect() {
    if (m_stagedLive && (busy() || connected()))
        return;
    if (m_stagedLive)
        qInfo("SH_N5_STAGE_ACCOUNT_BEGIN");
    m_account->restore();
}

void HealthModel::startStagedSync() {
    if (!m_stagedLive || readEnabled() || busy() || !connected())
        return;
    m_stagedSyncAllowed = true;
    qInfo("SH_N5_STAGE_SYNC_ALLOWED");
    m_refreshTimer.start();
    refresh();
}

void HealthModel::requestRead() {
    if (!readEnabled() || !connected())
        return;
    m_readQueued = true;
    if (!busy())
        refresh();
}

void HealthModel::refresh() {
    if (!readEnabled() || !connected() || busy())
        return;
    if (m_stagedLive)
        qInfo("SH_N5_STAGE_READ_BEGIN");
    m_readQueued          = false;
    m_readGeneration      = m_generation;
    auto token            = m_account->token();
    m_cancel              = std::make_shared<std::atomic_bool>(false);
    const auto cancelled  = m_cancel;
    m_status              = QStringLiteral("Refreshing Google Health");
    const auto fetch      = m_fetch;
    const auto query      = m_query;
    const auto date       = selectedDate();
    const auto historyEnd = rangeEnd();
    m_readDate            = date;
    if (m_summary.date.isValid() && m_summary.date != date) {
        m_summary = {};
        m_syncSummary.clear();
        notifyData();
        emit recordDayChanged();
    }
    m_readBaseline = m_summary;
    m_elapsed.start();
    m_reading = true;
    m_progressTimer.start();
    m_reader.setFuture(QtConcurrent::run([token, cancelled, fetch, date, query, historyEnd](
                                             QPromise<GoogleHealth::Summary> &promise) mutable {
        const auto progress = [&](const GoogleHealth::Summary &snapshot) {
            if (!cancelled->load())
                promise.addResult(snapshot);
        };
        auto result = fetch ? fetch(date, token, cancelled) :
                              GoogleHealth::fetchSession(
                                  date, token, [cancelled] { return cancelled->load(); }, query,
                                  progress, historyEnd);
        token.fill('\0');
        promise.addResult(std::move(result));
    }));
    emit sessionChanged();
}

QDate HealthModel::selectedDate() const {
    return QDate::currentDate().addDays(-m_dayOffset);
}

QString HealthModel::recordDate() const {
    return selectedDate().toString(Qt::ISODate);
}

bool HealthModel::needsRange() const {
    return m_query.enabled &&
        (!(m_summary.range.query == m_query) || m_summary.range.end != rangeEnd() ||
         m_summary.range.issue != GoogleHealth::Issue::None || m_summary.range.partial);
}

void HealthModel::setRecordDayOffset(int offset) {
    if (!sh_day_valid(offset) || offset == m_dayOffset)
        return;
    m_dayOffset = offset;
    ++m_generation;
    m_cancel->store(true);
    m_readQueued   = false;
    m_readBaseline = {};
    m_summary      = connected() ? m_dayCache.value(selectedDate()) : GoogleHealth::Summary{};
    m_status.clear();
    m_syncSummary = sessionActive() ?
        QStringLiteral("Session snapshot · ") + syncCaption(m_summary) :
        QString{};
    emit recordDayChanged();
    notifyData();
    emit sessionChanged();
    if (connected() && (!sessionActive() || m_summary.incomplete || needsRange()))
        requestRead();
}

QVariantList HealthModel::heartRateZones(int maximum, int resting) const {
    QVariantList result;
    for (int band = 0; band < 5; ++band) {
        const double lower = sh_zone_boundary(maximum, resting, band, false);
        const double upper = sh_zone_boundary(maximum, resting, band, true);
        if (lower < 0)
            return {};
        result.append(QVariantMap{{"lower", lower}, {"upper", upper}});
    }
    return result;
}

void HealthModel::seedSession(GoogleHealth::Summary summary) {
    pendingSummary = std::move(summary);
}

bool HealthModel::sessionActive() const {
    return m_summary.date.isValid();
}

QString HealthModel::sessionStatus() const {
    if (m_reading) {
        if (m_readGeneration != m_generation)
            return QStringLiteral("Switching record view · finishing previous read");
        const auto phase = m_summary.provisional ? QStringLiteral("Syncing origins and history") :
                                                   QStringLiteral("Syncing Google Health");
        return QStringLiteral("%1 · %2 · %3s")
            .arg(phase, recordDate())
            .arg(m_elapsed.elapsed() / 1000);
    }
    if (!m_status.isEmpty())
        return m_status;
    if (!sessionActive())
        return QStringLiteral("Not connected · No health records");
    return QStringLiteral("Google Health · all sources · %1")
               .arg(m_summary.date.toString(Qt::ISODate)) +
        (m_syncSummary.isEmpty() ? QString{} : QStringLiteral(" · ") + m_syncSummary) +
        (m_summary.fetchedAt.isValid() ?
             QStringLiteral(" · Fetched %1")
                 .arg(m_summary.fetchedAt.toLocalTime().toString("HH:mm")) :
             QString{}) +
        (m_summary.sourceState == GoogleHealth::SourceState::Partial ?
             QStringLiteral(" · Origins partial") :
             QString{}) +
        (m_query.enabled &&
                 (m_summary.range.issue != GoogleHealth::Issue::None || m_summary.range.partial) ?
             QStringLiteral(" · History partial") :
             QString{});
}

QString HealthModel::sourceNote() const {
    using GoogleHealth::SourceState;
    if (!sessionActive())
        return QStringLiteral("Record origins appear after Google sync");
    if (m_summary.sourceState == SourceState::NotRead)
        return m_summary.provisional ? QStringLiteral("Daily data ready · reading record origins") :
                                       QStringLiteral("Record origins not read");
    if (m_summary.sourceState == SourceState::Denied)
        return QStringLiteral("Source access not granted");
    auto text = m_summary.sourceState == SourceState::Partial ?
        QStringLiteral("Origin details incomplete · ") :
        QString{};
    text += QStringLiteral("%1 datasets checked · %2 records")
                .arg(m_summary.sourceCategories)
                .arg(m_summary.sourceRecordCount);
    if (m_summary.unknownOrigins)
        text += QStringLiteral(" · %1 origins not reported").arg(m_summary.unknownOrigins);
    if (m_summary.omittedOrigins)
        text += QStringLiteral(" · %1 more origin groups").arg(m_summary.omittedOrigins);
    if (m_summary.sourceIssue != GoogleHealth::Issue::None)
        text += QStringLiteral(" · ") +
            GoogleHealth::issueText({GoogleHealth::Status::Held, -1, false, m_summary.sourceIssue,
                                     m_summary.sourceHttpStatus});
    return text;
}

QString HealthModel::syncCoverage() const {
    if (!sessionActive())
        return {};
    int checked = 0;
    for (const auto &metric : m_summary.metrics)
        if (!metric.stale && metric.status != GoogleHealth::Status::Held &&
            metric.status != GoogleHealth::Status::Denied)
            ++checked;
    const auto daily = QStringLiteral("Daily categories: %1 of %2 checked")
                           .arg(checked)
                           .arg(m_summary.metrics.size());
    if (m_summary.sourceExpected == 0)
        return daily;
    return daily +
        QStringLiteral(" · Origins: %1 of %2 checked")
            .arg(m_summary.sourceCategories)
            .arg(m_summary.sourceExpected);
}

QString HealthModel::syncIssues() const {
    if (!sessionActive())
        return {};
    using namespace GoogleHealth;
    QStringList lines;
    const auto  append = [&](const QString &phase, int id, const Metric &metric) {
        // Widget names and messages are fixed code strings. Never include
        // Metric.value, descriptions, provider resource names, or payloads.
        auto       detail     = issueText(metric);
        const auto checkpoint = checkText(metric.check);
        if (!checkpoint.isEmpty())
            detail += QStringLiteral(" [%1]").arg(checkpoint);
        lines.append(QStringLiteral("%1 · %2 · %3")
                         .arg(phase, QString::fromUtf8(sh_widget_name(id)), detail));
    };
    for (auto it = m_summary.metrics.cbegin(); it != m_summary.metrics.cend(); ++it)
        if (it->status == Status::Held || it->stale)
            append(QStringLiteral("Daily"), it.key(), it.value());
    const auto excluded =
        QStringLiteral("Skin temperature variation · Records outside selected date excluded");
    if (m_summary.metrics.value(13).temperatureDateFiltered)
        lines.append(QStringLiteral("Daily · ") + excluded);
    if (m_summary.sourceTemperatureDateFiltered)
        lines.append(QStringLiteral("Origins · ") + excluded);
    if (m_summary.range.query.enabled && m_summary.range.temperatureDateFiltered)
        lines.append(QStringLiteral(
            "History · Skin temperature variation · Records outside selected window excluded"));
    for (auto it = m_summary.sourceFailures.cbegin(); it != m_summary.sourceFailures.cend(); ++it) {
        Metric failure{Status::Held, -1, false, it->issue, it->httpStatus};
        failure.check = it->check;
        append(QStringLiteral("Origins"), it.key(), failure);
    }
    for (const auto series : {0, 1})
        if (m_summary.incompleteHistory.contains(series))
            lines.append(
                series == 0 ?
                    QStringLiteral("Overview history · Steps · Read incomplete") :
                    QStringLiteral("Overview history · Resting heart rate · Read incomplete"));
    if (m_summary.range.query.enabled &&
        (m_summary.range.issue != Issue::None || m_summary.range.partial))
        append(QStringLiteral("History"), m_summary.range.query.metric,
               {Status::Held, -1, false, m_summary.range.issue, m_summary.range.httpStatus});
    return lines.join('\n');
}

QVariantList HealthModel::sourceOrigins() const {
    QVariantList result;
    if (!sessionActive())
        return result;
    for (const auto &origin : m_summary.origins) {
        auto ids = origin.categories.values();
        std::sort(ids.begin(), ids.end());
        QStringList categories;
        for (const auto id : ids)
            categories.append(QString::fromUtf8(sh_widget_name(id)));
        result.append(QVariantMap{{"label", origin.label},
                                  {"detail", categories.join(QStringLiteral(" · "))},
                                  {"records", origin.records}});
    }
    return result;
}

QVariantList HealthModel::sourceSleepRecords() const {
    QVariantList result;
    if (!sessionActive())
        return result;
    for (const auto &record : m_summary.sleepRecords)
        result.append(QVariantMap{
            {"origin", record.origin},
            {"schedule", record.schedule},
            {"duration",
             record.minutes < 0 ? QString::fromUtf8("—") : HealthFormat::value(2, record.minutes)},
            {"selected", record.selected}});
    return result;
}

QString HealthModel::sourceSleepNote() const {
    if (!sessionActive())
        return {};
    auto text = m_summary.sleepRecords.isEmpty() ?
        QStringLiteral("No individual sleep records provided for this day.") :
        QStringLiteral("Individual sleep records · not added together.");
    if (m_summary.omittedSleepRecords)
        text += QStringLiteral(" %1 more records not shown.").arg(m_summary.omittedSleepRecords);
    if (m_summary.sourceState == GoogleHealth::SourceState::Partial)
        text += QStringLiteral(" Origin details incomplete.");
    return text;
}

void HealthModel::clearSession() {
    if (m_stagedLive)
        return;
    const bool hadState = sessionActive() || !m_summary.metrics.isEmpty() || connected() ||
        m_account->pending() || m_account->remembered();
    const auto generation = ++m_generation;
    m_cancel->store(true);
    m_readQueued = false;
    clearRecords();
    // Always allow keyring cleanup to be retried, even with no visible records.
    // A synchronous account stateChanged already invalidates the model and
    // publishes sessionChanged; only publish the local transition otherwise.
    m_account->disconnectAccount();
    if (hadState && m_generation == generation)
        emit sessionChanged();
}

QVariantList HealthModel::dashboardSlots() const {
    return m_widgets;
}

QStringList HealthModel::catalog() const {
    QStringList result;
    for (int id = 0; id < sh_widget_count(); ++id)
        result.append(QString::fromUtf8(sh_widget_name(id)));
    return result;
}

QVariantMap HealthModel::metric(int id, bool live) const {
    QVariantMap result{
        {QStringLiteral("name"), QString::fromUtf8(sh_widget_name(id))},
        {QStringLiteral("value"), QString::fromUtf8("—")},
        {QStringLiteral("detail"),
         id < 0 || id >= sh_widget_count() ? QStringLiteral("Unknown widget") :
                                             QStringLiteral("Not synced")},
        {QStringLiteral("graph"), 0},
        {QStringLiteral("multiple"), false},
    };
    if (!live || !sessionActive())
        return result;
    if (m_summary.descriptions.contains(id)) {
        result["value"] = m_summary.descriptions.value(id);
        if (id == 3 && !sleepSegments().isEmpty())
            result["graph"] = 2;
        const auto origin = m_summary.metrics.value(2).origin;
        result["detail"]  = QStringLiteral("Google Health · primary sleep · ") +
            (origin.isEmpty() ? QStringLiteral("origin not reported") : origin);
        if (m_summary.metrics.value(2).stale)
            result["detail"] = readingDetail(m_summary.metrics.value(2));
        return result;
    }
    if (id == 19) {
        result["value"]  = m_summary.fetchedAt.isValid() ?
            m_summary.fetchedAt.toLocalTime().toString(Qt::ISODate) :
            QStringLiteral("—");
        result["detail"] = QStringLiteral("Fetched time · record day %1")
                               .arg(m_summary.date.toString(Qt::ISODate));
        return result;
    }
    if (!m_summary.metrics.contains(id)) {
        if (id == 3 || id == 10) {
            const auto sleep = m_summary.metrics.value(2);
            result["detail"] = sleep.status == GoogleHealth::Status::Held ?
                readingDetail(sleep) :
                sleep.status == GoogleHealth::Status::Missing ?
                QStringLiteral("No sleep record for this date") :
                QStringLiteral("Details not provided by Google Health");
        } else {
            result["detail"] = QStringLiteral("Not available from this source");
        }
        return result;
    }
    const auto metric = m_summary.metrics.value(id);
    using GoogleHealth::Status;
    switch (metric.status) {
        case Status::Available:
            result["value"]  = HealthFormat::value(id, metric.value);
            result["detail"] = metric.estimated ?
                QStringLiteral("Provider estimate · Google Health") :
                id == 13 ?
                QStringLiteral("Night minus provider baseline · temperature difference") :
                id == 1  ? QStringLiteral("Daily average · Google Health") :
                id == 12 ? QStringLiteral("Google Health · UTC date key") :
                           QStringLiteral("Google Health · all sources");
            if (metric.stale)
                result["detail"] = readingDetail(metric);
            else if (!metric.origin.isEmpty())
                result["detail"] = result["detail"].toString().replace(
                                       QStringLiteral(" · all sources"), QString{}) +
                    QStringLiteral(" · ") + metric.origin;
            break;
        case Status::Denied:
            result["detail"] = QStringLiteral("Access not granted or expired");
            break;
        case Status::Multiple:
            result["value"]    = HealthFormat::variations(id, metric);
            result["detail"]   = multipleDetail(metric);
            result["multiple"] = true;
            break;
        case Status::Held: result["detail"] = readingDetail(metric); break;
        case Status::Missing:
            result["detail"] = (metric.issue == GoogleHealth::Issue::BaselineUnavailable ||
                                metric.issue == GoogleHealth::Issue::NoMatchingRecordDate) ?
                GoogleHealth::issueText(metric) :
                QStringLiteral("No record for selected day");
            break;
    }
    if (metric.temperatureDateFiltered && metric.status != Status::Missing)
        result["detail"] = result["detail"].toString() + QStringLiteral(" · Other dates excluded");
    return result;
}

QVariantList HealthModel::history(int series) const {
    QVariantList result;
    for (const auto value : m_summary.history.value(series))
        result.append(value == GoogleHealth::MissingHistoryReading ? QVariant{} :
                                                                     QVariant::fromValue(value));
    return result;
}

void HealthModel::setStepGoal(int goal) {
    auto state     = m_preferences;
    state.stepGoal = goal;
    commitPreferences(state);
}

double HealthModel::stepProgress() const {
    const auto steps = m_summary.metrics.value(0);
    return sessionActive() && steps.status == GoogleHealth::Status::Available && stepGoal() > 0 ?
        double(steps.value) / stepGoal() :
        -1.0;
}

namespace {
    QString sessionAnalytics(const GoogleHealth::SleepTimeline &timeline, bool stale) {
        if (stale)
            return QStringLiteral("Stage analysis withheld · previous reading.");
        if (sh_session_percentage(timeline.duration, 0) < 0 || timeline.periods.size() > 2048)
            return QStringLiteral("Stage analysis unavailable.");
        qint64 end = 0, covered = 0, asleep = 0;
        bool   classified = true;
        for (const auto &period : timeline.periods) {
            if (period.offset < end || period.offset > timeline.duration || period.duration <= 0 ||
                period.duration > timeline.duration - period.offset)
                return QStringLiteral("Stage analysis unavailable.");
            end = period.offset + period.duration;
            covered += period.duration;
            if (QStringList{"LIGHT", "DEEP", "REM", "ASLEEP"}.contains(period.type))
                asleep += period.duration;
            else if (period.type != "AWAKE")
                classified = false;
        }
        const auto percent = [](int tenths) {
            return QStringLiteral("%1%").arg(tenths / 10.0, 0, 'f', 1);
        };
        const auto coverage = QStringLiteral("Reported stage coverage: %1 of session elapsed time.")
                                  .arg(percent(sh_session_percentage(timeline.duration, covered)));
        if (covered != timeline.duration || !classified)
            return coverage +
                QStringLiteral(" Asleep/session withheld · gaps or unclassified stages.");
        return coverage +
            QStringLiteral(" Reported asleep/session: %1 · not in-bed sleep efficiency.")
                .arg(percent(sh_session_percentage(timeline.duration, asleep)));
    }
}

QVariantMap HealthModel::sleepTimeline(int session) const {
    if (!sessionActive() || session < -1 || session >= m_summary.sleepRecords.size())
        return {};
    const auto timeline =
        session == -1 ? m_summary.primaryTimeline : m_summary.sleepRecords.at(session).timeline;
    if (timeline.duration <= 0 || timeline.periods.isEmpty())
        return {};
    const auto stageName = [](const QString &type) {
        if (type == "AWAKE")
            return QStringLiteral("Awake");
        if (type == "LIGHT")
            return QStringLiteral("Light");
        if (type == "DEEP")
            return QStringLiteral("Deep");
        if (type == "REM")
            return QStringLiteral("REM");
        if (type == "ASLEEP")
            return QStringLiteral("Asleep (unspecified)");
        if (type == "RESTLESS")
            return QStringLiteral("Restless");
        return QStringLiteral("Unclassified");
    };
    const auto durationText = [](qint64 milliseconds) {
        const auto seconds = milliseconds / 1000;
        return QStringLiteral("%1h %2m %3s")
            .arg(seconds / 3600)
            .arg(seconds / 60 % 60)
            .arg(seconds % 60);
    };
    QVariantList          periods, totals;
    QMap<QString, qint64> durations;
    qint64                covered = 0;
    for (const auto &period : timeline.periods) {
        periods.append(QVariantMap{{"type", period.type},
                                   {"label", stageName(period.type)},
                                   {"offset", double(period.offset) / timeline.duration},
                                   {"fraction", double(period.duration) / timeline.duration},
                                   {"start", period.start},
                                   {"end", period.end},
                                   {"duration", durationText(period.duration)}});
        durations[period.type] += period.duration;
        covered += period.duration;
    }
    if (covered < timeline.duration)
        durations["GAP"] = timeline.duration - covered;
    for (const auto &type :
         QStringList{"AWAKE", "LIGHT", "DEEP", "REM", "ASLEEP", "RESTLESS", "UNKNOWN", "GAP"}) {
        const auto duration = durations.value(type);
        if (duration > 0)
            totals.append(QVariantMap{
                {"type", type},
                {"label", type == "GAP" ? QStringLiteral("Not reported") : stageName(type)},
                {"duration", durationText(duration)},
                {"fraction", double(duration) / timeline.duration}});
    }
    return {{"periods", periods},
            {"totals", totals},
            {"start", timeline.start},
            {"end", timeline.end},
            {"stale", session == -1 && m_summary.metrics.value(2).stale},
            {"gap", covered < timeline.duration},
            {"analytics",
             sessionAnalytics(timeline, session == -1 && m_summary.metrics.value(2).stale)}};
}

QVariantList HealthModel::sleepSegments() const {
    QVariantList result;
    for (const auto &name : m_summary.stageTotals.keys())
        if (!QStringList{"AWAKE", "LIGHT", "DEEP", "REM"}.contains(name))
            return {};
    int total = 0;
    for (const auto minutes : m_summary.stageTotals)
        total += int(minutes);
    if (!total)
        return result;
    for (const auto &name : {QString("AWAKE"), QString("LIGHT"), QString("DEEP"), QString("REM")}) {
        const auto minutes = m_summary.stageTotals.value(name);
        if (minutes <= 0)
            continue;
        const int stage = name == "AWAKE" ? 0 : name == "DEEP" ? 2 : name == "REM" ? 3 : 1;
        result.append(QVariantMap{
            {"duration", minutes}, {"stage", stage}, {"total", total}, {"label", name}});
    }
    return result;
}

bool HealthModel::saveWidgets(const QVariantList &selection) {
    auto state    = m_preferences;
    state.widgets = selection;
    for (int i = 0; i < selection.size() && i < 4; ++i)
        if (!sh_style_valid(selection[i].toInt(), state.styles[i].toInt()))
            state.styles[i] = 0;
    return commitPreferences(state);
}

bool HealthModel::saveLayout(const QVariantList &selection, const QVariantList &styles) {
    auto state    = m_preferences;
    state.widgets = selection;
    state.styles  = styles;
    return commitPreferences(state);
}

void HealthModel::resetWidgets() {
    auto state    = m_preferences;
    state.widgets = Preferences::State{}.widgets;
    state.styles  = Preferences::State{}.styles;
    commitPreferences(state);
}
