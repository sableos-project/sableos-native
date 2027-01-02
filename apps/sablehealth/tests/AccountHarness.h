// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "NativeAccount.h"
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QPointer>
#include <QTcpSocket>
#include <QTemporaryFile>
#include <QUrlQuery>
#include <QtTest>
#include <QMutex>
#include <QMutexLocker>
#include <atomic>

namespace NativeTest {
    class MemoryStore final : public CredentialStore {
        QMutex     mutex;
        QByteArray data;

      public:
        std::atomic<Status> state{Status::Ready};
        std::atomic_int     saves{0}, removals{0};
        QByteArray          snapshot() {
            QMutexLocker lock(&mutex);
            return data;
        }
        Result probe() override {
            return {state.load(), {}};
        }
        Result load() override {
            QMutexLocker lock(&mutex);
            return {state != Status::Ready ? state.load() :
                        data.isEmpty()     ? Status::Missing :
                                             Status::Ready,
                    data};
        }
        Result save(const QByteArray &value) override {
            QMutexLocker lock(&mutex);
            if (state != Status::Ready)
                return {state.load(), {}};
            data = value;
            ++saves;
            return {Status::Ready, {}};
        }
        Result remove() override {
            QMutexLocker lock(&mutex);
            data.fill('\0');
            data.clear();
            ++removals;
            return {Status::Ready, {}};
        }
    };
    class TestAccount final : public NativeAccount {
        bool browserCalled = false;

      public:
        TestAccount(QNetworkAccessManager *network, Browser browser,
                    std::shared_ptr<CredentialStore> store = std::make_shared<MemoryStore>())
            : NativeAccount(
                  network,
                  [this, browser = std::move(browser)](const QUrl &url) {
                      browserCalled = true;
                      return browser(url);
                  },
                  nullptr, std::move(store)) {}
        void authorize(const QUrl &url) {
            browserCalled = false;
            NativeAccount::authorize(url);
            QVERIFY2(QTest::qWaitFor([this] { return browserCalled || !pending(); }, 3000),
                     "Authorization did not launch or finish within the bounded wait");
        }
    };
    QByteArray tokenBody() {
        return QJsonDocument(QJsonObject{{"scope", NativeAccount::scopes().join(' ')},
                                         {"token_type", "Bearer"},
                                         {"access_token", "synthetic.token"},
                                         {"expires_in", 3600},
                                         {"refresh_token", "synthetic.refresh"}})
            .toJson();
    }
    class Reply final : public QNetworkReply {
      public:
        QByteArray data;
        bool       closeBeforeReady = false;
        bool       closeAfterReady  = false;
        explicit Reply(QByteArray body, QObject *parent, int status = 200, int delay = 0,
                       QNetworkReply::NetworkError networkError = QNetworkReply::NoError)
            : QNetworkReply(parent)
            , data(std::move(body)) {
            setAttribute(QNetworkRequest::HttpStatusCodeAttribute, status);
            if (status >= 400)
                setError(ContentAccessDenied, "synthetic");
            if (networkError != QNetworkReply::NoError)
                setError(networkError, "synthetic-private-error");
            open(QIODevice::ReadOnly | QIODevice::Unbuffered);
            QTimer::singleShot(delay, this, [this] { deliver(); });
        }
        void deliver() {
            if (isFinished())
                return;
            if (closeBeforeReady)
                QIODevice::close();
            emit readyRead();
            if (!isFinished()) {
                if (closeAfterReady)
                    QIODevice::close();
                setFinished(true);
                emit finished();
            }
        }
        void abort() override {
            if (isFinished())
                return;
            setError(OperationCanceledError, "synthetic");
            QIODevice::close();
            setFinished(true);
            emit finished();
        }
        void retryAfter(const QByteArray &value) {
            setRawHeader("Retry-After", value);
        }
        qint64 bytesAvailable() const override {
            return data.size() + QNetworkReply::bytesAvailable();
        }
        qint64 readData(char *out, qint64 count) override {
            const auto size = qMin(count, qint64(data.size()));
            if (!size)
                return -1;
            memcpy(out, data.constData(), size_t(size));
            data.remove(0, size);
            return size;
        }
    };
    class Manager final : public QNetworkAccessManager {
      public:
        QByteArray body = tokenBody();
        QByteArray lastForm;
        int        calls = 0;
        QByteArray identity =
            "{\"name\":\"users/me/identity\",\"healthUserId\":\"synthetic-health-id\"}";
        int                         identityStatus = 200;
        int                         identityDelay  = 0;
        int                         identityCalls  = 0;
        QList<QNetworkRequest>      identityRequests;
        QList<QNetworkRequest>      tokenRequests;
        QList<int>                  identityStatuses;
        int                         tokenStatus   = 200;
        QNetworkReply::NetworkError identityError = QNetworkReply::NoError;
        QNetworkReply::NetworkError tokenError    = QNetworkReply::NoError;
        QByteArray                  identityRetryAfter;
        bool                        closeToken       = false;
        bool                        closeIdentity    = false;
        bool                        closeBeforeReady = false;
        QPointer<Reply>             identityReply;
        QNetworkReply *createRequest(Operation operation, const QNetworkRequest &request,
                                     QIODevice *data) override {
            if (operation == GetOperation) {
                ++identityCalls;
                identityRequests.append(request);
                Q_ASSERT(request.url().toString() ==
                         "https://health.googleapis.com/v4/users/me/identity");
                Q_ASSERT(request.rawHeader("Authorization") == "Bearer synthetic.token");
                Q_ASSERT(!data);
                Q_ASSERT(request.attribute(QNetworkRequest::RedirectPolicyAttribute).toInt() ==
                         QNetworkRequest::ManualRedirectPolicy);
                const auto status =
                    identityStatuses.isEmpty() ? identityStatus : identityStatuses.takeFirst();
                identityReply = new Reply(identity, this, status, identityDelay, identityError);
                identityReply->closeBeforeReady = closeIdentity && closeBeforeReady;
                identityReply->closeAfterReady  = closeIdentity;
                if (!identityRetryAfter.isEmpty())
                    identityReply->retryAfter(identityRetryAfter);
                return identityReply;
            }
            ++calls;
            tokenRequests.append(request);
            Q_ASSERT(operation == PostOperation);
            Q_ASSERT(request.url().toString() == "https://oauth2.googleapis.com/token");
            Q_ASSERT(data);
            lastForm = data->readAll();
            Q_ASSERT(lastForm.contains("code_verifier=") ||
                     lastForm.contains("grant_type=refresh_token"));
            auto *reply             = new Reply(body, this, tokenStatus, 0, tokenError);
            reply->closeBeforeReady = closeToken && closeBeforeReady;
            reply->closeAfterReady  = closeToken;
            return reply;
        }
    };
    void callback(const QUrl &url, const QByteArray &code, bool validState = true) {
        const QUrlQuery auth(url);
        const auto      redirect = QUrl(auth.queryItemValue("redirect_uri"));
        auto           *socket   = new QTcpSocket;
        QObject::connect(socket, &QTcpSocket::disconnected, socket, &QObject::deleteLater);
        QObject::connect(socket, &QTcpSocket::connected, socket, [=] {
            socket->write(
                "GET /?state=" + (validState ? auth.queryItemValue("state").toLatin1() : "wrong") +
                "&" + code + " HTTP/1.1\r\nHost: 127.0.0.1:" + QByteArray::number(redirect.port()) +
                "\r\n\r\n");
        });
        socket->connectToHost("127.0.0.1", quint16(redirect.port()));
    }
}
