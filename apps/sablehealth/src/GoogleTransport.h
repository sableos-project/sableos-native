// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "GoogleHealth.h"
#include <QElapsedTimer>
#include <QNetworkAccessManager>

namespace GoogleHealth {
    // One bounded, session-only read transport; never logs URLs, payloads or tokens.
    class Transport {
      public:
        Transport(QNetworkAccessManager &manager, QByteArray token, std::function<bool()> cancelled,
                  ReadLimits limits);
        // Preserve a single absolute ceiling while reserving bounded time for later phases.
        void     beginPhase(int budgetMs);
        void     preload(const QList<Request> &plans);
        Response fetch(const Request &plan);
        qint64   elapsedMs() const {
            return m_budget.elapsed();
        }
        int requestCount() const {
            return m_requests;
        }

      private:
        QList<Response>            batch(const QList<Request> &plans);
        static QByteArray          key(const Request &plan);
        Issue                      stopReason() const;
        QNetworkAccessManager     &m_manager;
        QByteArray                 m_token;
        std::function<bool()>      m_cancelled;
        ReadLimits                 m_limits;
        QElapsedTimer              m_budget;
        qint64                     m_phaseEnd = 0;
        QMap<QByteArray, Response> m_cache;
        int                        m_requests = 0;
        int                        m_denied   = 0;
    };
}
