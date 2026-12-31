// SPDX-License-Identifier: Apache-2.0
#include "GoogleTransport.h"
#include <QEventLoop>
#include <QNetworkReply>
#include <QTimer>
#include <memory>
#include <utility>

namespace GoogleHealth {
    namespace {
        constexpr qsizetype MaxBody = 512 * 1024;
        struct Pending {
            QByteArray body;
            Issue      issue = Issue::None;
        };
        Response completed(QNetworkReply *reply, Pending &pending) {
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            if (reply->isReadable())
                pending.body += reply->readAll();
            else if (status == 200 && reply->error() == QNetworkReply::NoError &&
                     pending.issue == Issue::None)
                pending.issue = Issue::Network;
            if (pending.body.size() > MaxBody)
                pending.issue = Issue::InvalidResponse;
            if (pending.issue != Issue::None)
                return {0,
                        {},
                        pending.issue,
                        pending.issue == Issue::InvalidResponse ? Check::BodyLimit : Check::None};
            if (status != 200)
                return {status, {}, status ? Issue::Http : Issue::Network};
            if (reply->error() != QNetworkReply::NoError)
                return {0, {}, Issue::Network};
            return {status, pending.body};
        }
        class Batch {
          public:
            Batch(QNetworkAccessManager &manager, const QByteArray &token, ReadLimits limits,
                  std::function<Issue()> stopped, int &requests, int &denied)
                : manager(manager)
                , token(token)
                , limits(limits)
                , stopped(std::move(stopped))
                , requests(requests)
                , denied(denied) {}

            QList<Response> run(const QList<Request> &input, int remaining) {
                plans = input;
                results.resize(plans.size());
                budget.start();
                totalRemaining = remaining;
                QObject::connect(&poll, &QTimer::timeout, &loop, [this] { pump(); });
                poll.start(qMin(100, limits.requestMs));
                pump();
                if (!pending.isEmpty())
                    loop.exec();
                return results;
            }

          private:
            void stop(Issue reason) {
                while (next < plans.size())
                    results[next++] = {denied, {}, denied ? Issue::Http : reason};
                const auto active = pending;
                for (auto it = active.cbegin(); it != active.cend(); ++it) {
                    it.value()->issue = denied ? Issue::Cancelled : reason;
                    it.key()->abort();
                }
            }
            void pump() {
                const auto reason = stopped();
                if (denied || reason != Issue::None)
                    stop(reason);
                else
                    while (next < plans.size() && pending.size() < 3)
                        submit(next++);
                if (pending.isEmpty() && next == plans.size())
                    loop.quit();
            }
            void finish(qsizetype index, QNetworkReply *reply,
                        const std::shared_ptr<Pending> &state) {
                results[index] = completed(reply, *state);
                state->body.fill('\0');
                pending.remove(reply);
                reply->deleteLater();
                if (results[index].status == 401 || results[index].status == 403)
                    denied = results[index].status;
                QTimer::singleShot(0, &loop, [this] { pump(); });
            }
            void submit(qsizetype index) {
                const auto     &plan = plans[index];
                QNetworkRequest request(plan.url);
                request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                                     QNetworkRequest::ManualRedirectPolicy);
                request.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
                request.setRawHeader("Authorization", "Bearer " + token);
                request.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
                request.setRawHeader("Accept", "application/json");
                auto *reply =
                    plan.body.isEmpty() ? manager.get(request) : manager.post(request, plan.body);
                ++requests;
                reply->setReadBufferSize(MaxBody + 1);
                auto state = std::make_shared<Pending>();
                pending.insert(reply, state);
                auto *deadline = new QTimer(reply);
                deadline->setSingleShot(true);
                const int  remaining = int(qMax<qint64>(1, totalRemaining - budget.elapsed()));
                const auto timeoutIssue =
                    remaining < limits.requestMs ? Issue::TimeLimit : Issue::Timeout;
                QObject::connect(deadline, &QTimer::timeout, &loop, [reply, state, timeoutIssue] {
                    state->issue = timeoutIssue;
                    reply->abort();
                });
                QObject::connect(reply, &QNetworkReply::readyRead, &loop, [reply, state] {
                    if (!reply->isReadable())
                        return;
                    state->body += reply->readAll();
                    if (state->body.size() > MaxBody) {
                        state->issue = Issue::InvalidResponse;
                        reply->abort();
                    }
                });
                QObject::connect(reply, &QNetworkReply::finished, &loop,
                                 [this, reply, state, index, deadline] {
                                     deadline->stop();
                                     finish(index, reply, state);
                                 });
                deadline->start(qMin(limits.requestMs, remaining));
            }
            QNetworkAccessManager                          &manager;
            const QByteArray                               &token;
            ReadLimits                                      limits;
            std::function<Issue()>                          stopped;
            int                                            &requests;
            int                                            &denied;
            QList<Request>                                  plans;
            QList<Response>                                 results;
            QMap<QNetworkReply *, std::shared_ptr<Pending>> pending;
            QEventLoop                                      loop;
            QTimer                                          poll;
            QElapsedTimer                                   budget;
            int                                             totalRemaining = 0;
            qsizetype                                       next           = 0;
        };

    }

    Transport::Transport(QNetworkAccessManager &manager, QByteArray token,
                         std::function<bool()> cancelled, ReadLimits limits)
        : m_manager(manager)
        , m_token(std::move(token))
        , m_cancelled(std::move(cancelled))
        , m_limits(limits) {
        m_budget.start();
        m_phaseEnd = m_limits.totalMs;
    }

    void Transport::beginPhase(int budgetMs) {
        m_phaseEnd = qMin(qint64(m_limits.totalMs), m_budget.elapsed() + qMax(0, budgetMs));
        // A plan which was never completed due to a phase ceiling may be needed
        // independently by the selected history window. Do not reuse that failure.
        for (auto it = m_cache.begin(); it != m_cache.end();) {
            if (it->issue == Issue::TimeLimit)
                it = m_cache.erase(it);
            else
                ++it;
        }
    }

    QByteArray Transport::key(const Request &plan) {
        return plan.url.toEncoded() + '\n' + plan.body;
    }

    Issue Transport::stopReason() const {
        if (m_cancelled && m_cancelled())
            return Issue::Cancelled;
        return m_budget.elapsed() >= m_phaseEnd ? Issue::TimeLimit : Issue::None;
    }

    QList<Response> Transport::batch(const QList<Request> &plans) {
        Batch reader(
            m_manager, m_token, m_limits, [this] { return stopReason(); }, m_requests, m_denied);
        return reader.run(plans, int(qMax<qint64>(0, m_phaseEnd - m_budget.elapsed())));
    }

    void Transport::preload(const QList<Request> &plans) {
        QList<Request> missing;
        for (const auto &plan : plans)
            if (!m_cache.contains(key(plan)))
                missing.append(plan);
        if (missing.isEmpty())
            return;
        const auto responses = batch(missing);
        for (qsizetype i = 0; i < missing.size(); ++i)
            m_cache.insert(key(missing[i]), responses[i]);
    }

    Response Transport::fetch(const Request &plan) {
        if (m_denied)
            return {m_denied, {}, Issue::Http};
        const auto stopped = stopReason();
        // Completed replies remain useful after a budget expiry, but never after cancellation.
        if (stopped == Issue::Cancelled)
            return {0, {}, stopped};
        const auto id = key(plan);
        if (m_cache.contains(id))
            return m_cache.value(id);
        if (stopped != Issue::None)
            return {0, {}, stopped};
        return batch({plan}).first();
    }
}
