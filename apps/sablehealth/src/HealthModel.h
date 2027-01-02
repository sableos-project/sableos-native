// SPDX-License-Identifier: Apache-2.0
#pragma once

#include "GoogleHealth.h"
#include "NativeAccount.h"
#include "Preferences.h"
#include "Core.h"
#include <QFutureWatcher>
#include <QElapsedTimer>
#include <QTimer>
#include <atomic>
#include <memory>
#include <QObject>
#include <QStringList>
#include <QVariant>
#include <QtQml/qqmlregistration.h>

class HealthModel : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(int stepGoal READ stepGoal WRITE setStepGoal NOTIFY preferencesChanged)
    Q_PROPERTY(QString appearance READ appearance WRITE setAppearance NOTIFY preferencesChanged)
    Q_PROPERTY(QVariantList dashboardStyles READ dashboardStyles NOTIFY preferencesChanged)
    Q_PROPERTY(QString preferencesStatus READ preferencesStatus NOTIFY preferencesChanged)
    Q_PROPERTY(QVariantList rangeMetrics READ rangeMetrics CONSTANT)
    Q_PROPERTY(int rangeMetric READ rangeMetric WRITE setRangeMetric NOTIFY sessionChanged)
    Q_PROPERTY(int rangeMetricIndex READ rangeMetricIndex NOTIFY sessionChanged)
    Q_PROPERTY(int rangeDays READ rangeDays WRITE setRangeDays NOTIFY sessionChanged)
    Q_PROPERTY(int rangeDayOffset READ rangeDayOffset WRITE setRangeDayOffset NOTIFY sessionChanged)
    Q_PROPERTY(QString rangeEndDate READ rangeEndDate NOTIFY sessionChanged)
    Q_PROPERTY(QString rangeTitle READ rangeTitle NOTIFY sessionChanged)
    Q_PROPERTY(QString rangeUnit READ rangeUnit NOTIFY sessionChanged)
    Q_PROPERTY(int rangePlot READ rangePlot NOTIFY sessionChanged)
    Q_PROPERTY(QString rangeStatus READ rangeStatus NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList rangeRows READ rangeRows NOTIFY dataChanged)
    Q_PROPERTY(QVariantMap rangeAnalytics READ rangeAnalytics NOTIFY dataChanged)
    Q_PROPERTY(bool sessionActive READ sessionActive NOTIFY dataChanged)
    Q_PROPERTY(QString sessionStatus READ sessionStatus NOTIFY statusChanged)
    Q_PROPERTY(QVariantList metricRows READ metricRows NOTIFY dataChanged)
    Q_PROPERTY(QVariantList stageSegments READ sleepSegments NOTIFY dataChanged)
    Q_PROPERTY(QVariantMap primarySleepTimeline READ primarySleepTimeline NOTIFY dataChanged)
    Q_PROPERTY(QVariantList stepsHistory READ stepsHistory NOTIFY dataChanged)
    Q_PROPERTY(QVariantList restingHistory READ restingHistory NOTIFY dataChanged)
    Q_PROPERTY(bool stepsHistoryStale READ stepsHistoryStale NOTIFY dataChanged)
    Q_PROPERTY(bool restingHistoryStale READ restingHistoryStale NOTIFY dataChanged)
    Q_PROPERTY(double stepGoalProgress READ stepProgress NOTIFY stepProgressChanged)
    Q_PROPERTY(QString syncCoverage READ syncCoverage NOTIFY dataChanged)
    Q_PROPERTY(QString syncIssues READ syncIssues NOTIFY dataChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY sessionChanged)
    Q_PROPERTY(bool connected READ connected NOTIFY sessionChanged)
    Q_PROPERTY(bool remembered READ remembered NOTIFY sessionChanged)
    Q_PROPERTY(bool stagedLive READ stagedLive CONSTANT)
    Q_PROPERTY(bool readEnabled READ readEnabled NOTIFY sessionChanged)
    Q_PROPERTY(QVariantList dashboardSlots READ dashboardSlots NOTIFY dashboardSlotsChanged)
    Q_PROPERTY(QStringList catalog READ catalog CONSTANT)
    Q_PROPERTY(bool clientAvailable READ clientAvailable CONSTANT)
    Q_PROPERTY(QString defaultGoogleClientPath READ defaultGoogleClientPath CONSTANT)
    Q_PROPERTY(
        int recordDayOffset READ recordDayOffset WRITE setRecordDayOffset NOTIFY recordDayChanged)
    Q_PROPERTY(QString recordDate READ recordDate NOTIFY recordDayChanged)
    Q_PROPERTY(QString sourceNote READ sourceNote NOTIFY dataChanged)
    Q_PROPERTY(QVariantList sourceOrigins READ sourceOrigins NOTIFY dataChanged)
    Q_PROPERTY(QVariantList sourceSleepRecords READ sourceSleepRecords NOTIFY dataChanged)
    Q_PROPERTY(QString sourceSleepNote READ sourceSleepNote NOTIFY dataChanged)

  public:
    using Reader = std::function<GoogleHealth::Summary(QDate, const QByteArray &,
                                                       const std::shared_ptr<std::atomic_bool> &)>;
    explicit HealthModel(QObject *parent = nullptr);
    ~HealthModel() override;
    HealthModel(NativeAccount *account, Reader reader, QObject *parent = nullptr);
    static void seedSession(GoogleHealth::Summary summary);
    int         stepGoal() const {
        return m_preferences.stepGoal;
    }
    void                    setStepGoal(int goal);
    Q_INVOKABLE double      stepProgress() const;
    Q_INVOKABLE QVariantMap sleepTimeline(int session = -1) const;
    QString                 appearance() const {
        return m_preferences.appearance;
    }
    void         setAppearance(const QString &appearance);
    QVariantList dashboardStyles() const {
        return m_preferences.styles;
    }
    QString preferencesStatus() const {
        return m_preferencesStatus;
    }
    Q_INVOKABLE bool    saveLayout(const QVariantList &selection, const QVariantList &styles);
    Q_INVOKABLE QString widgetAvailability(int id) const;
    Q_INVOKABLE bool    visualSupported(int id) const {
        return sh_style_valid(id, 1);
    }
    Q_INVOKABLE void openHistory();
    Q_INVOKABLE void closeHistory();
    QVariantList     rangeMetrics() const;
    int              rangeMetric() const {
        return m_query.metric;
    }
    int rangeMetricIndex() const;
    int rangeDays() const {
        return m_query.days;
    }
    void setRangeMetric(int id);
    void setRangeDays(int days);
    int  rangeDayOffset() const {
        return m_rangeDayOffset;
    }
    void             setRangeDayOffset(int offset);
    QString          rangeEndDate() const;
    QString          rangeTitle() const;
    QString          rangeUnit() const;
    int              rangePlot() const;
    QString          rangeStatus() const;
    QVariantList     rangeRows() const;
    QVariantMap      rangeAnalytics() const;
    bool             sessionActive() const;
    QString          sessionStatus() const;
    Q_INVOKABLE void clearSession();
    Q_INVOKABLE void connectGoogle(const QUrl &file);
    Q_INVOKABLE void connectGooglePath(const QString &path);
    QString          defaultGoogleClientPath() const;
    bool             clientAvailable() const;
    int              recordDayOffset() const {
        return m_dayOffset;
    }
    QString                  recordDate() const;
    void                     setRecordDayOffset(int offset);
    QString                  sourceNote() const;
    QVariantList             sourceOrigins() const;
    QVariantList             sourceSleepRecords() const;
    QString                  sourceSleepNote() const;
    Q_INVOKABLE void         refresh();
    Q_INVOKABLE QVariantList heartRateZones(int maximum, int resting) const;
    bool                     busy() const;
    bool                     connected() const;
    bool                     remembered() const {
        return m_account->remembered();
    }
    Q_INVOKABLE void reconnect();
    Q_INVOKABLE void startStagedSync();
    bool             stagedLive() const {
        return m_stagedLive;
    }
    bool readEnabled() const {
        return !m_stagedLive || m_stagedSyncAllowed;
    }
    QVariantList            dashboardSlots() const;
    QStringList             catalog() const;
    Q_INVOKABLE QVariantMap metric(int id, bool live = true) const;
    QVariantList            metricRows() const {
        return m_metricRows;
    }
    QVariantMap primarySleepTimeline() const {
        return sleepTimeline();
    }
    QVariantList stepsHistory() const {
        return history(0);
    }
    QVariantList restingHistory() const {
        return history(1);
    }
    bool stepsHistoryStale() const {
        return historyStale(0);
    }
    bool restingHistoryStale() const {
        return historyStale(1);
    }
    QString                  syncCoverage() const;
    QString                  syncIssues() const;
    Q_INVOKABLE QVariantList history(int series) const;
    Q_INVOKABLE bool         historyStale(int series) const {
        return m_summary.staleHistory.contains(series);
    }
    Q_INVOKABLE QVariantList sleepSegments() const;
    Q_INVOKABLE bool         saveWidgets(const QVariantList &selection);
    Q_INVOKABLE void         resetWidgets();

  signals:
    void preferencesChanged();
    void sessionChanged();
    void statusChanged();
    void dataChanged();
    void stepProgressChanged();
    void dashboardSlotsChanged();
    void recordDayChanged();

  private:
    bool                                  commitPreferences(const Preferences::State &state);
    void                                  changeRange(GoogleHealth::HistoryQuery query);
    void                                  invalidateRange();
    QDate                                 rangeEnd() const;
    void                                  requestRead();
    void                                  notifyData();
    void                                  clearRecords();
    void                                  finishRead();
    void                                  publishDaily(const GoogleHealth::Summary &snapshot);
    void                                  retainSnapshot();
    bool                                  needsRange() const;
    QDate                                 selectedDate() const;
    QString                               syncCaption(const GoogleHealth::Summary &summary) const;
    Preferences::State                    m_preferences;
    QString                               m_preferencesFile = Preferences::path();
    QString                               m_preferencesStatus;
    GoogleHealth::HistoryQuery            m_query;
    bool                                  m_stagedLive        = false;
    bool                                  m_stagedSyncAllowed = false;
    bool                                  m_reading           = false;
    bool                                  m_retriedAccess     = false;
    bool                                  m_readQueued        = false;
    QVariantList                          m_widgets;
    QVariantList                          m_metricRows;
    GoogleHealth::Summary                 m_summary;
    GoogleHealth::Summary                 m_readBaseline;
    QMap<QDate, GoogleHealth::Summary>    m_dayCache;
    QDate                                 m_readDate;
    NativeAccount                        *m_account;
    Reader                                m_fetch;
    QFutureWatcher<GoogleHealth::Summary> m_reader;
    QTimer                                m_refreshTimer;
    QTimer                                m_progressTimer;
    QElapsedTimer                         m_elapsed;
    int                                   m_dayOffset      = 0;
    int                                   m_rangeDayOffset = 0;
    QString                               m_status;
    QString                               m_syncSummary;
    std::shared_ptr<std::atomic_bool>     m_cancel     = std::make_shared<std::atomic_bool>(true);
    quint64                               m_generation = 0;
    quint64                               m_readGeneration = 0;
};
