// SPDX-License-Identifier: Apache-2.0
#include "NativeAccount.h"
#include "GoogleHealth.h"
#include <QFutureWatcher>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QSet>
#include <QUrlQuery>
#include <QtConcurrent>

namespace {
    bool clientValid(const QByteArray &client, const QByteArray &secret) {
        return client.endsWith(".apps.googleusercontent.com") && client.size() <= 512 &&
            !client.contains('\0') && !client.contains('\n') && secret.size() <= 512;
    }
}

void NativeAccount::storeCall(std::function<CredentialStore::Result(CredentialStore &)> action,
                              std::function<void(CredentialStore::Result)>              complete) {
    const auto generation = m_generation;
    auto      *watcher    = new QFutureWatcher<CredentialStore::Result>(this);
    connect(watcher, &QFutureWatcher<CredentialStore::Result>::finished, this,
            [this, watcher, generation, complete = std::move(complete)] {
                auto result = watcher->result();
                watcher->deleteLater();
                if (generation == m_generation)
                    complete(result);
                result.value.fill('\0');
            });
    watcher->setFuture(QtConcurrent::run(
        &m_storePool, [store = m_store, action = std::move(action)] { return action(*store); }));
}

QByteArray NativeAccount::credentials() const {
    return QJsonDocument(QJsonObject{{"schema", 1},
                                     {"client_id", QString::fromLatin1(m_client)},
                                     {"client_secret", QString::fromLatin1(m_secret)},
                                     {"refresh_token", QString::fromLatin1(m_refresh)},
                                     {"scope", scopes().join(' ')}})
        .toJson(QJsonDocument::Compact);
}

bool NativeAccount::loadCredentials(const QByteArray &bytes) {
    if (bytes.isEmpty() || bytes.size() > 8192)
        return false;
    const auto doc = QJsonDocument::fromJson(bytes);
    if (!doc.isObject())
        return false;
    const auto row = doc.object();
    if (row.size() != 5 || row.value("schema") != 1 ||
        row.value("scope").toString() != scopes().join(' ') || !row.value("client_id").isString() ||
        !row.value("client_secret").isString() || !row.value("refresh_token").isString())
        return false;
    m_client  = row.value("client_id").toString().toLatin1();
    m_secret  = row.value("client_secret").toString().toLatin1();
    m_refresh = row.value("refresh_token").toString().toLatin1();
    return clientValid(m_client, m_secret) && GoogleHealth::validToken(m_refresh);
}

void NativeAccount::disconnectAccount(QString reason) {
    endSession();
    if (m_preserveSavedConnection) {
        emit stateChanged(
            reason.isEmpty() ?
                QStringLiteral("Diagnostic session ended · Saved connection retained") :
                reason);
        return;
    }
    m_remembered = false;
    storeCall(
        [](CredentialStore &store) { return store.remove(); },
        [this, reason](CredentialStore::Result result) {
            const auto message = result.status == CredentialStore::Status::Ready ?
                QStringLiteral("Disconnected · Saved Google connection removed") :
                result.status == CredentialStore::Status::CleanupPending ?
                QStringLiteral(
                    "Disconnected · Automatic connection disabled · Keyring cleanup pending") :
                QStringLiteral("Disconnected for this session · Saved connection could not be "
                               "removed; retry Disconnect");
            emit       stateChanged(reason.isEmpty() ? message :
                                                       reason + QStringLiteral(" · ") + message);
        });
}

void NativeAccount::restore() {
    if (pending() || connected())
        return;
    endSession();
    m_deadline.start(60000);
    emit stateChanged(QStringLiteral("Restoring Google Health connection"));
    storeCall([](CredentialStore &store) { return store.load(); },
              [this](CredentialStore::Result result) {
                  if (result.status == CredentialStore::Status::Missing) {
                      m_remembered = false;
                      fail(QStringLiteral("Connect Google Health once to get started"));
                      return;
                  }
                  m_remembered = true;
                  if (result.status != CredentialStore::Status::Ready) {
                      fail(QStringLiteral("Saved connection unavailable · Unlock the system "
                                          "keyring and Retry connection"));
                      return;
                  }
                  if (!loadCredentials(result.value)) {
                      m_remembered = false;
                      const auto reason =
                          QStringLiteral("Saved connection invalid · Connect Google Health again");
                      disconnectAccount(reason);
                      emit stateChanged(reason);
                      return;
                  }
                  m_needsSave = false;
                  renew();
              });
}

void NativeAccount::renew() {
    if (m_refreshing || m_refresh.isEmpty())
        return;
    m_refreshing = true;
    m_deadline.start(60000);
    m_identityAttempts = 0;
    emit      stateChanged(QStringLiteral("Refreshing Google connection"));
    QUrlQuery fields;
    fields.addQueryItem("client_id", QString::fromLatin1(m_client));
    fields.addQueryItem("client_secret", QString::fromLatin1(m_secret));
    fields.addQueryItem("refresh_token", QString::fromLatin1(m_refresh));
    fields.addQueryItem("grant_type", "refresh_token");
    QNetworkRequest request(QUrl(QStringLiteral("https://oauth2.googleapis.com/token")));
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                         QNetworkRequest::ManualRedirectPolicy);
    request.setTransferTimeout(15000);
    request.setHeader(QNetworkRequest::ContentTypeHeader,
                      QStringLiteral("application/x-www-form-urlencoded"));
    const auto encoded =
        fields.query(QUrl::FullyEncoded).replace(QChar(0x2b), QStringLiteral("%2B"));
    readReply(
        m_network->post(request, encoded.toUtf8()),
        [this](QNetworkReply *reply, const QByteArray &body) { acceptResponse(reply, body); });
}

void NativeAccount::refreshAccess() {
    if (pending())
        return;
    if (m_refresh.isEmpty())
        restore();
    else
        renew();
}

void NativeAccount::acceptResponse(QNetworkReply *response, const QByteArray &body) {
    const auto row    = QJsonDocument::fromJson(body).object();
    const auto status = response->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    if (m_refreshing &&
        (row.value("error").toString() == "invalid_grant" || status == 401 || status == 403)) {
        const auto reason =
            QStringLiteral("Google access expired or was revoked · Connect Google Health again");
        disconnectAccount(reason);
        emit stateChanged(reason);
        return;
    }
    const auto failure = responseMessage(response, body);
    if (!failure.isEmpty()) {
        fail((m_refreshing ? QStringLiteral("Google connection could not be refreshed · ") :
                             QStringLiteral("Authorization failed · ")) +
             failure);
        return;
    }
    auto checked = row;
    if (m_refreshing && !checked.contains("scope"))
        checked["scope"] = scopes().join(' ');
    const auto token   = acceptedToken(QJsonDocument(checked).toJson(QJsonDocument::Compact));
    const auto expiry  = row.value("expires_in").toInt();
    const auto refresh = row.value("refresh_token").toString().toLatin1();
    if (token.isEmpty() || expiry < 1 || expiry > 86400 ||
        (!m_refreshing && !GoogleHealth::validToken(refresh)) ||
        (row.contains("refresh_token") && !GoogleHealth::validToken(refresh))) {
        fail(QStringLiteral(
            "Authorization failed · Required permissions or renewable token response invalid"));
        return;
    }
    if (!refresh.isEmpty()) {
        m_needsSave = m_needsSave || refresh != m_refresh;
        m_refresh   = refresh;
    }
    m_candidate = token;
    m_verifier.fill('\0');
    m_verifier.clear();
    m_candidateExpiry.start(expiry * 1000);
    m_refreshing = false;
    checkIdentity();
}

void NativeAccount::saveVerified() {
    if (!m_needsSave) {
        promote();
        return;
    }
    const auto bytes = credentials();
    storeCall([bytes](CredentialStore &store) { return store.save(bytes); },
              [this](CredentialStore::Result result) {
                  if (result.status != CredentialStore::Status::Ready) {
                      fail(QStringLiteral("Secure connection could not be saved · Unlock the "
                                          "system keyring and reconnect"));
                      return;
                  }
                  m_remembered = true;
                  m_needsSave  = false;
                  promote();
              });
}

void NativeAccount::promote() {
    if (m_candidateExpiry.remainingTime() <= 0 || m_deadline.remainingTime() <= 0) {
        fail(QStringLiteral("Google approval expired · Retry connection"));
        return;
    }
    m_token = std::move(m_candidate);
    m_expiry.start(m_candidateExpiry.remainingTime());
    m_candidateExpiry.stop();
    m_deadline.stop();
    m_renewal.start(qMax(1000, m_expiry.remainingTime() - 60000));
    emit authorized();
}
