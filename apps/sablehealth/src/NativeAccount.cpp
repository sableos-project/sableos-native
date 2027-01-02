// SPDX-License-Identifier: Apache-2.0
#include "NativeAccount.h"
#include "GoogleHealth.h"
#include <QCryptographicHash>
#include <QDesktopServices>
#include <QFutureWatcher>
#include <QtConcurrent>
#include <QElapsedTimer>
#include <QFile>
#include <QJsonDocument>
#include <QJsonArray>
#include <QJsonObject>
#include <QNetworkProxy>
#include <QNetworkReply>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSet>
#include <QTcpSocket>
#include <QUrlQuery>
#include <algorithm>
#include <memory>
#include <utility>

namespace {
    QByteArray randomText() {
        QByteArray bytes(32, '\0');
        for (int i = 0; i < bytes.size(); ++i)
            bytes[i] = char(QRandomGenerator::system()->generate() & 0xff);
        return bytes.toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
    }

    QString safeReason(const QByteArray &body) {
        static const QSet<QString> allowed{"ACCOUNT_NOT_LINKED",
                                           "MISSING_OAUTH_SCOPE",
                                           "DISALLOWED_OAUTH_SCOPES",
                                           "API_PRIVATE_PREVIEW_ACCESS_DENIED",
                                           "DATA_ACCESS_DENIED",
                                           "RESOURCE_PERMISSION_DENIED",
                                           "ACCESS_TOKEN_SCOPE_INSUFFICIENT",
                                           "SERVICE_DISABLED",
                                           "RATE_LIMIT_EXCEEDED",
                                           "CONSUMER_INVALID",
                                           "BILLING_DISABLED",
                                           "UNAUTHENTICATED",
                                           "PERMISSION_DENIED",
                                           "FAILED_PRECONDITION",
                                           "RESOURCE_EXHAUSTED",
                                           "UNAVAILABLE",
                                           "INTERNAL",
                                           "DEADLINE_EXCEEDED",
                                           "INVALID_ARGUMENT",
                                           "NOT_FOUND",
                                           "invalid_grant",
                                           "invalid_client",
                                           "access_denied",
                                           "invalid_request",
                                           "temporarily_unavailable",
                                           "server_error",
                                           "invalid_scope"};
        const auto                 error = QJsonDocument::fromJson(body).object().value("error");
        for (const auto &entry : error.toObject().value("details").toArray()) {
            const auto reason = entry.toObject().value("reason").toString();
            if (allowed.contains(reason))
                return reason;
        }
        const auto reason =
            error.isString() ? error.toString() : error.toObject().value("status").toString();
        return allowed.contains(reason) ? reason : QString{};
    }

    QString responseFailure(QNetworkReply *reply, const QByteArray &body) {
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status && status != 200) {
            const auto reason = safeReason(body);
            return QStringLiteral("HTTP %1").arg(status) +
                (reason.isEmpty() ? QString{} : QStringLiteral(" · ") + reason);
        }
        switch (reply->error()) {
            case QNetworkReply::NoError:
                return status == 200 ? QString{} : QStringLiteral("Missing HTTP status");
            case QNetworkReply::SslHandshakeFailedError:
                return QStringLiteral("TLS certificate/handshake failed");
            case QNetworkReply::HostNotFoundError:
                return QStringLiteral("Google host could not be resolved");
            case QNetworkReply::TimeoutError: return QStringLiteral("Google request timed out");
            case QNetworkReply::TemporaryNetworkFailureError:
                return QStringLiteral("Temporary network failure");
            default: return QStringLiteral("Network error %1").arg(int(reply->error()));
        }
    }

    struct IdentityProgress {
        QElapsedTimer elapsed;
        QString       phase    = QStringLiteral("connection pending");
        bool          timedOut = false;
    };

    std::shared_ptr<IdentityProgress> observeIdentity(QNetworkReply *reply, int timeout) {
        auto progress = std::make_shared<IdentityProgress>();
        progress->elapsed.start();
        QObject::connect(reply, &QNetworkReply::socketStartedConnecting, reply,
                         [progress] { progress->phase = QStringLiteral("connecting"); });
        QObject::connect(reply, &QNetworkReply::encrypted, reply,
                         [progress] { progress->phase = QStringLiteral("TLS ready"); });
        QObject::connect(reply, &QNetworkReply::requestSent, reply,
                         [progress] { progress->phase = QStringLiteral("request sent"); });
        QObject::connect(reply, &QNetworkReply::metaDataChanged, reply, [progress] {
            progress->phase = QStringLiteral("response headers received");
        });
        auto *timer = new QTimer(reply);
        timer->setObjectName(QStringLiteral("identityRequestDeadline"));
        timer->setSingleShot(true);
        timer->setTimerType(Qt::PreciseTimer);
        QObject::connect(reply, &QNetworkReply::finished, timer, &QTimer::stop);
        QObject::connect(timer, &QTimer::timeout, reply, [timer, reply, progress] {
            timer->stop();
            progress->timedOut = true;
            reply->abort();
        });
        timer->start(timeout);
        return progress;
    }
}

NativeAccount::NativeAccount(QObject *parent)
    : NativeAccount(new QNetworkAccessManager, QDesktopServices::openUrl, parent) {
    m_network->setParent(this);
    m_network->setProxy(QNetworkProxy::NoProxy);
}

NativeAccount::NativeAccount(QNetworkAccessManager *network, Browser browser, QObject *parent,
                             std::shared_ptr<CredentialStore> store)
    : QObject(parent)
    , m_network(network)
    , m_browser(std::move(browser))
    , m_store(store ? std::move(store) : std::make_shared<SecretServiceStore>()) {
    m_storePool.setMaxThreadCount(1);
    m_renewal.setSingleShot(true);
    connect(&m_renewal, &QTimer::timeout, this, &NativeAccount::renew);
    m_deadline.setSingleShot(true);
    m_expiry.setSingleShot(true);
    m_candidateExpiry.setSingleShot(true);
    connect(&m_candidateExpiry, &QTimer::timeout, this,
            [this] { fail(QStringLiteral("Google verification expired · Retry connection")); });
    m_deadline.setTimerType(Qt::PreciseTimer);
    m_expiry.setTimerType(Qt::PreciseTimer);
    // Candidate verification must never round the provider's token lifetime up.
    m_candidateExpiry.setTimerType(Qt::PreciseTimer);
    connect(&m_server, &QTcpServer::newConnection, this, &NativeAccount::receiveCallback);
    connect(&m_deadline, &QTimer::timeout, this,
            [this] { fail(QStringLiteral("Authorization timed out")); });
    connect(&m_expiry, &QTimer::timeout, this, [this] {
        if (!pending())
            renew();
        emit stateChanged(QStringLiteral("Refreshing saved Google connection"));
    });
}

QStringList NativeAccount::scopes() {
    const QString prefix = QStringLiteral("https://www.googleapis.com/auth/googlehealth.");
    return {prefix + "activity_and_fitness.readonly",
            prefix + "health_metrics_and_measurements.readonly", prefix + "sleep.readonly"};
}

QByteArray NativeAccount::challenge(const QByteArray &verifier) {
    return QCryptographicHash::hash(verifier, QCryptographicHash::Sha256)
        .toBase64(QByteArray::Base64UrlEncoding | QByteArray::OmitTrailingEquals);
}

QByteArray NativeAccount::acceptedToken(const QByteArray &body) {
    if (body.size() > 16384)
        return {};
    const auto object   = QJsonDocument::fromJson(body).object();
    const auto granted  = object.value("scope").toString().split(' ', Qt::SkipEmptyParts);
    const auto expected = scopes();
    if (QSet<QString>(granted.begin(), granted.end()) !=
            QSet<QString>(expected.begin(), expected.end()) ||
        object.value("token_type").toString().compare("Bearer", Qt::CaseInsensitive) != 0)
        return {};
    const auto token = object.value("access_token").toString().toLatin1();
    return GoogleHealth::validToken(token) ? token : QByteArray{};
}

QByteArray NativeAccount::token() const {
    return connected() ? m_token : QByteArray{};
}
bool NativeAccount::connected() const {
    return !m_token.isEmpty() && m_expiry.remainingTime() > 0;
}
bool NativeAccount::pending() const {
    return m_deadline.isActive();
}

NativeAccount::~NativeAccount() {
    endSession();
    m_storePool.waitForDone();
}

void NativeAccount::endSession() {
    const bool changed = !m_client.isEmpty() || connected() || m_server.isListening();
    ++m_generation;
    m_server.close();
    m_deadline.stop();
    m_expiry.stop();
    m_candidateExpiry.stop();
    m_renewal.stop();
    m_identityAttempts = 0;
    m_refreshing       = false;
    m_needsSave        = false;
    auto identityReply = m_identityReply;
    m_identityReply    = nullptr;
    if (identityReply && !identityReply->isFinished())
        identityReply->abort();
    for (auto *buffer :
         {&m_client, &m_secret, &m_state, &m_verifier, &m_token, &m_candidate, &m_refresh}) {
        buffer->fill('\0');
        buffer->clear();
    }
    if (changed)
        emit stateChanged(QStringLiteral("Not connected · No health records"));
}

void NativeAccount::fail(const QString &message) {
    endSession();
    emit stateChanged(message);
}

void NativeAccount::authorize(const QUrl &clientFile) {
    disconnectAccount();
    QFile file(clientFile.toLocalFile());
    if (!clientFile.isLocalFile() || !file.open(QIODevice::ReadOnly) || file.size() > 16384) {
        fail(QStringLiteral("Choose a Google Desktop client JSON file"));
        return;
    }
    const auto client =
        QJsonDocument::fromJson(file.read(16385)).object().value("installed").toObject();
    m_client = client.value("client_id").toString().toLatin1();
    m_secret = client.value("client_secret").toString().toLatin1();
    if (!m_client.endsWith(".apps.googleusercontent.com") || m_client.size() > 512 ||
        m_secret.size() > 512 || !m_server.listen(QHostAddress::LocalHost, 0)) {
        fail(QStringLiteral("Desktop client or local callback unavailable"));
        return;
    }
    m_deadline.start(180000);
    storeCall([](CredentialStore &store) { return store.probe(); },
              [this](CredentialStore::Result result) {
                  if (result.status != CredentialStore::Status::Ready) {
                      fail(QStringLiteral(
                          "Secure keyring unavailable or locked · Unlock it, then retry"));
                      return;
                  }
                  beginConsent();
              });
}

void NativeAccount::beginConsent() {
    m_needsSave  = true;
    m_refreshing = false;
    m_state      = randomText();
    m_verifier   = randomText();
    // Google Desktop OAuth requires a loopback redirect, not a public HTTP server.
    QUrl redirect;
    redirect.setScheme(QStringLiteral("http"));
    redirect.setHost(QStringLiteral("127.0.0.1"));
    redirect.setPort(m_server.serverPort());
    redirect.setPath(QStringLiteral("/"));
    m_redirect = redirect.toString();
    QUrl      url(QStringLiteral("https://accounts.google.com/o/oauth2/v2/auth"));
    QUrlQuery fields;
    for (const auto &field : QList<QPair<QString, QString>>{
             {"client_id", QString::fromLatin1(m_client)},
             {"redirect_uri", m_redirect},
             {"response_type", "code"},
             {"scope", scopes().join(' ')},
             {"state", QString::fromLatin1(m_state)},
             {"code_challenge", QString::fromLatin1(challenge(m_verifier))},
             {"code_challenge_method", "S256"},
             {"access_type", "offline"},
             {"prompt", "consent"}})
        fields.addQueryItem(field.first, field.second);
    url.setQuery(fields);
    m_deadline.start(180000);
    emit stateChanged(QStringLiteral("Complete Google consent in your browser"));
    if (!m_browser(url))
        fail(QStringLiteral("System browser unavailable"));
}

void NativeAccount::receiveCallback() {
    auto *socket = m_server.nextPendingConnection();
    if (!socket)
        return;
    socket->setParent(this);
    socket->setReadBufferSize(8193);
    const auto generation = m_generation;
    auto      *timer      = new QTimer(socket);
    timer->setSingleShot(true);
    connect(timer, &QTimer::timeout, socket, &QTcpSocket::abort);
    timer->start(3000);
    connect(socket, &QTcpSocket::disconnected, socket, &QObject::deleteLater);
    connect(socket, &QTcpSocket::readyRead, this, [this, socket, generation] {
        if (socket->bytesAvailable() > 8192 || generation != m_generation) {
            socket->abort();
            return;
        }
        const auto request = socket->peek(8192);
        if (!request.contains("\r\n\r\n"))
            return;
        socket->readAll();
        const auto      lines  = request.split('\n');
        const auto      first  = lines.first().trimmed().split(' ');
        const auto      target = first.size() == 3 ? QUrl::fromEncoded(first.at(1)) : QUrl{};
        const QUrlQuery query(target);
        const auto      host =
            QByteArray("Host: 127.0.0.1:") + QByteArray::number(m_server.serverPort());
        const bool correctHost =
            std::any_of(lines.begin(), lines.end(), [&](const QByteArray &line) {
                return line.trimmed().toLower() == host.toLower();
            });
        const bool valid = first.size() == 3 && first.first() == "GET" && target.isRelative() &&
            target.path() == "/" && correctHost && !m_state.isEmpty() &&
            query.allQueryItemValues("state").size() == 1 &&
            query.queryItemValue("state").toLatin1() == m_state;
        socket->write(valid ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 400 Bad Request\r\n");
        socket->write("Content-Type: text/plain\r\nCache-Control: no-store\r\nReferrer-Policy: "
                      "no-referrer\r\nConnection: close\r\n\r\nReturn to Sable Health.");
        socket->disconnectFromHost();
        if (!valid)
            return;
        const auto code = query.queryItemValue("code").toLatin1();
        if (query.hasQueryItem("error") || query.allQueryItemValues("code").size() != 1 ||
            code.isEmpty() || code.size() > 4096) {
            fail(QStringLiteral("Google consent was not granted"));
            return;
        }
        m_server.close();
        m_state.fill('\0');
        m_state.clear();
        exchange(code);
    });
}

void NativeAccount::exchange(const QByteArray &code) {
    emit      stateChanged(QStringLiteral("Google approval received · Completing sign-in"));
    QUrlQuery fields;
    for (const auto &field :
         QList<QPair<QString, QString>>{{"client_id", QString::fromLatin1(m_client)},
                                        {"client_secret", QString::fromLatin1(m_secret)},
                                        {"code", QString::fromLatin1(code)},
                                        {"redirect_uri", m_redirect},
                                        {"code_verifier", QString::fromLatin1(m_verifier)},
                                        {"grant_type", "authorization_code"}})
        fields.addQueryItem(field.first, field.second);
    QNetworkRequest request(QUrl(QStringLiteral("https://oauth2.googleapis.com/token")));
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::ManualRedirectPolicy);
    request.setTransferTimeout(15000);
    request.setHeader(QNetworkRequest::ContentTypeHeader,
                      QStringLiteral("application/x-www-form-urlencoded"));
    const auto encoded =
        fields.query(QUrl::FullyEncoded).replace(QChar(0x2b), QStringLiteral("%2B"));
    auto *reply = m_network->post(request, encoded.toUtf8());
    readReply(reply, [this](QNetworkReply *response, const QByteArray &body) {
        acceptResponse(response, body);
    });
}

void NativeAccount::readReply(QNetworkReply                                           *reply,
                              std::function<void(QNetworkReply *, const QByteArray &)> complete) {
    reply->setReadBufferSize(16385);
    auto       body       = std::make_shared<QByteArray>();
    const auto generation = m_generation;
    connect(reply, &QNetworkReply::readyRead, this, [reply, body] {
        if (!reply->isReadable())
            return;
        body->append(reply->readAll());
        if (body->size() > 16384)
            reply->abort();
    });
    connect(
        reply, &QNetworkReply::finished, this,
        [this, reply, body, generation, complete = std::move(complete)] {
            reply->deleteLater();
            if (reply->isReadable())
                body->append(reply->readAll());
            if (generation == m_generation) {
                if (body->size() > 16384)
                    fail(QStringLiteral("Google response exceeded the safe limit"));
                else if (!reply->isReadable() && reply->error() == QNetworkReply::NoError &&
                         reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() == 200)
                    fail(
                        QStringLiteral("Google response closed before completion · Connect again"));
                else
                    complete(reply, *body);
            }
            body->fill('\0');
            body->clear();
        });
}

void NativeAccount::checkIdentity() {
    const int timeout =
        std::min({30000, m_deadline.remainingTime(), m_candidateExpiry.remainingTime()});
    if (timeout <= 0) {
        fail(QStringLiteral("Authorization expired · Connect again"));
        return;
    }
    ++m_identityAttempts;
    emit stateChanged(QStringLiteral("Checking Google Health account connection"));
    // Small profile reads use a fresh HTTPS/HTTP1 connection, not a reused HTTP2 session.
    m_network->clearConnectionCache();
    QNetworkRequest request(
        QUrl(QStringLiteral("https://health.googleapis.com/v4/users/me/identity")));
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::ManualRedirectPolicy);
    request.setAttribute(QNetworkRequest::Http2AllowedAttribute, false);
    request.setRawHeader("Connection", "close");
    request.setTransferTimeout(timeout);
    request.setRawHeader("Authorization", "Bearer " + m_candidate);
    request.setRawHeader("Accept", "application/json");
    auto *reply         = m_network->get(request);
    m_identityReply     = reply;
    const auto progress = observeIdentity(reply, timeout);
    readReply(reply, [this, progress, timeout](QNetworkReply *response, const QByteArray &body) {
        const auto status   = response->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const bool timedOut = progress->timedOut || progress->elapsed.hasExpired(timeout) ||
            response->error() == QNetworkReply::TimeoutError;
        if (status == 400 && safeReason(body) == "ACCOUNT_NOT_LINKED") {
            fail(QStringLiteral(
                "Link this personal account in the Google Health app, then Connect again"));
            return;
        }
        if (retryIdentity(response, timedOut))
            return;
        const auto failure = timedOut && (!status || status == 200) ?
            QStringLiteral("Google request timed out · %1 · attempt %2/2 · %3s")
                .arg(progress->phase)
                .arg(m_identityAttempts)
                .arg(progress->elapsed.elapsed() / 1000) :
            responseFailure(response, body);
        if (!failure.isEmpty()) {
            fail(QStringLiteral("Google Health account could not be verified · ") + failure);
            return;
        }
        const auto document = QJsonDocument::fromJson(body);
        if (!document.isObject()) {
            fail(QStringLiteral(
                "Google Health account could not be verified · Invalid JSON response"));
            return;
        }
        const auto                      id = document.object().value("healthUserId").toString();
        static const QRegularExpression identifier(QStringLiteral("^[A-Za-z0-9-]{1,63}$"));
        if (status != 200 || !identifier.match(id).hasMatch()) {
            fail(QStringLiteral(
                "Google Health account could not be verified · Invalid identity response"));
            return;
        }
        if (m_deadline.remainingTime() <= 0 || m_candidateExpiry.remainingTime() <= 0) {
            fail(QStringLiteral("Authorization expired · Connect again"));
            return;
        }
        saveVerified();
    });
}

bool NativeAccount::retryIdentity(QNetworkReply *response, bool timedOut) {
    const int  status    = response->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    const bool transient = QList<int>{500, 502, 503, 504}.contains(status) ||
        ((!status || status == 200) &&
         (timedOut ||
          QList<QNetworkReply::NetworkError>{
              QNetworkReply::TimeoutError, QNetworkReply::TemporaryNetworkFailureError,
              QNetworkReply::RemoteHostClosedError, QNetworkReply::NetworkSessionFailedError}
              .contains(response->error())));
    if (!transient || response->error() == QNetworkReply::SslHandshakeFailedError ||
        response->hasRawHeader("Retry-After") || m_identityAttempts >= 2 ||
        m_deadline.remainingTime() <= 500 || m_candidateExpiry.remainingTime() <= 500)
        return false;
    const auto generation = m_generation;
    emit       stateChanged(
        QStringLiteral("Google Health temporarily unavailable · Retrying verification once"));
    QTimer::singleShot(500, this, [this, generation] {
        if (generation == m_generation && pending() && m_deadline.remainingTime() > 0 &&
            m_candidateExpiry.remainingTime() > 0)
            checkIdentity();
    });
    return true;
}

QString NativeAccount::responseMessage(QNetworkReply *reply, const QByteArray &body) {
    return responseFailure(reply, body);
}
