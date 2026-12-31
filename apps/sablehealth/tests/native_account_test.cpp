// SPDX-License-Identifier: Apache-2.0
#include "AccountHarness.h"
#include <QSslConfiguration>
#include <QSslSocket>
using namespace NativeTest;

class NativeAccountTest : public QObject {
    Q_OBJECT
  private slots:
    void init() {
        QTest::failOnWarning(QRegularExpression("QIODevice::read.*device not open"));
    }

    void closedRepliesCannotPromoteCredentials_data() {
        QTest::addColumn<bool>("identity");
        QTest::addColumn<bool>("beforeReady");
        QTest::newRow("token-closed-before-read") << false << true;
        QTest::newRow("token-closed-after-read") << false << false;
        QTest::newRow("identity-closed-before-read") << true << true;
        QTest::newRow("identity-closed-after-read") << true << false;
    }

    void closedRepliesCannotPromoteCredentials() {
        QFETCH(bool, identity);
        QFETCH(bool, beforeReady);
        Manager manager;
        manager.closeToken       = !identity;
        manager.closeIdentity    = identity;
        manager.closeBeforeReady = beforeReady;
        QUrl        url;
        TestAccount account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QSignalSpy  state(&account, &NativeAccount::stateChanged),
            authorized(&account, &NativeAccount::authorized);
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(!account.pending());
        QVERIFY(!account.connected() && account.token().isEmpty());
        QCOMPARE(authorized.count(), 0);
        QCOMPARE(manager.identityCalls, identity ? 1 : 0);
        QVERIFY(state.last()[0].toString().contains("closed before completion"));
    }

    void rememberedConnectionSurvivesNewAccountWithoutBrowser() {
        auto           store = std::make_shared<MemoryStore>();
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        {
            Manager     manager;
            QUrl        url;
            TestAccount first(
                &manager,
                [&](const QUrl &value) {
                    url = value;
                    return true;
                },
                store);
            QSignalSpy authorized(&first, &NativeAccount::authorized);
            first.authorize(QUrl::fromLocalFile(client.fileName()));
            QCOMPARE(QUrlQuery(url).queryItemValue("access_type"), QStringLiteral("offline"));
            callback(url, "code=synthetic");
            QTRY_COMPARE(authorized.count(), 1);
            QVERIFY(first.connected() && first.remembered());
            QVERIFY(store->snapshot().contains("refresh_token"));
            QVERIFY(!store->snapshot().contains("access_token"));
        }
        QVERIFY(!store->snapshot().isEmpty());
        Manager     manager;
        int         browsers = 0;
        TestAccount restored(
            &manager,
            [&](const QUrl &) {
                ++browsers;
                return false;
            },
            store);
        QSignalSpy authorized(&restored, &NativeAccount::authorized);
        auto       body = QJsonDocument::fromJson(tokenBody()).object();
        body.remove("scope");
        body.remove("refresh_token");
        manager.body = QJsonDocument(body).toJson();
        restored.restore();
        QTRY_COMPARE(authorized.count(), 1);
        QCOMPARE(browsers, 0);
        QVERIFY(restored.connected());
        QCOMPARE(manager.identityCalls, 1);
        QVERIFY(manager.lastForm.contains("grant_type=refresh_token"));
        QVERIFY(!manager.lastForm.contains("code_verifier"));
        restored.disconnectAccount();
        QTRY_VERIFY(store->snapshot().isEmpty());
        QVERIFY(!restored.connected() && !restored.remembered());
        restored.restore();
        QTRY_VERIFY(!restored.pending());
        QCOMPARE(browsers, 0);
    }

    void savedConnectionFailuresNeverOpenBrowser_data() {
        QTest::addColumn<QString>("mode");
        for (const auto *mode : {"locked", "missing", "invalid", "network", "revoked",
                                 "wrong-scope", "rotation-save", "expired"})
            QTest::newRow(mode) << QString::fromLatin1(mode);
    }
    void savedConnectionFailuresNeverOpenBrowser() {
        QFETCH(QString, mode);
        auto       store = std::make_shared<MemoryStore>();
        const auto record =
            QJsonDocument(QJsonObject{{"schema", 1},
                                      {"client_id", "synthetic.apps.googleusercontent.com"},
                                      {"client_secret", ""},
                                      {"refresh_token", "synthetic.refresh"},
                                      {"scope", NativeAccount::scopes().join(' ')}})
                .toJson();
        store->save(mode == "invalid" ? QByteArray("invalid") : record);
        if (mode == "locked")
            store->state = CredentialStore::Status::Locked;
        if (mode == "missing")
            store->remove();
        Manager     manager;
        int         browsers = 0;
        TestAccount account(
            &manager,
            [&](const QUrl &) {
                ++browsers;
                return false;
            },
            store);
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        auto       body = QJsonDocument::fromJson(tokenBody()).object();
        if (mode == "network")
            manager.tokenError = QNetworkReply::TemporaryNetworkFailureError;
        if (mode == "revoked") {
            manager.tokenStatus = 400;
            body                = QJsonObject{{"error", "invalid_grant"}};
        }
        if (mode == "wrong-scope")
            body["scope"] = "writeonly";
        if (mode == "expired")
            body["expires_in"] = 0;
        if (mode == "rotation-save") {
            body["refresh_token"] = "synthetic.rotation";
            store->state          = CredentialStore::Status::Ready;
        }
        manager.body = QJsonDocument(body).toJson();
        if (mode == "rotation-save") {
            manager.identityDelay = 150;
            QTimer::singleShot(50, &account,
                               [store] { store->state = CredentialStore::Status::Unavailable; });
        }
        account.restore();
        QTRY_VERIFY(!account.pending());
        QVERIFY(!account.connected());
        QCOMPARE(authorized.count(), 0);
        QCOMPARE(browsers, 0);
        if (mode == "revoked" || mode == "invalid")
            QTRY_VERIFY(store->snapshot().isEmpty());
        if (mode == "network") {
            QVERIFY(account.remembered());
            QVERIFY(!store->snapshot().isEmpty());
        }
    }

    void invalidRestoredJsonNeverReachesNetwork_data() {
        QTest::addColumn<QString>("field");
        QTest::addColumn<QJsonValue>("invalid");
        QTest::newRow("schema") << QStringLiteral("schema") << QJsonValue(2);
        QTest::newRow("scope") << QStringLiteral("scope")
                               << QJsonValue(QStringLiteral("writeonly"));
        QTest::newRow("client") << QStringLiteral("client_id")
                                << QJsonValue(QStringLiteral("invalid-client"));
        QTest::newRow("token") << QStringLiteral("refresh_token")
                               << QJsonValue(QStringLiteral("invalid\n"));
        QTest::newRow("secret-type") << QStringLiteral("client_secret") << QJsonValue(1);
        QTest::newRow("extra-field") << QStringLiteral("unexpected") << QJsonValue(true);
    }

    void invalidRestoredJsonNeverReachesNetwork() {
        QFETCH(QString, field);
        QFETCH(QJsonValue, invalid);
        auto        store = std::make_shared<MemoryStore>();
        QJsonObject record{{"schema", 1},
                           {"client_id", "synthetic.apps.googleusercontent.com"},
                           {"client_secret", ""},
                           {"refresh_token", "synthetic.refresh"},
                           {"scope", NativeAccount::scopes().join(' ')}};
        record[field] = invalid;
        QCOMPARE(store->save(QJsonDocument(record).toJson()).status,
                 CredentialStore::Status::Ready);
        Manager     manager;
        int         browsers = 0;
        TestAccount account(
            &manager,
            [&](const QUrl &) {
                ++browsers;
                return false;
            },
            store);
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.restore();
        QTRY_VERIFY(!account.pending());
        QVERIFY(!account.connected());
        QCOMPARE(authorized.count(), 0);
        QCOMPARE(manager.calls, 0);
        QCOMPARE(manager.identityCalls, 0);
        QCOMPARE(browsers, 0);
        QTRY_VERIFY(store->snapshot().isEmpty());
    }

    void policyAndFailures() {
        QCOMPARE(NativeAccount::challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                 QByteArray("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"));
        QCOMPARE(NativeAccount::acceptedToken(tokenBody()), QByteArray("synthetic.token"));
        for (const QByteArray &body :
             {QByteArray("{}"), QByteArray("not-json"), QByteArray(16385, 'x')})
            QVERIFY(NativeAccount::acceptedToken(body).isEmpty());
        auto wrong     = QJsonDocument::fromJson(tokenBody()).object();
        wrong["scope"] = "writeonly";
        QVERIFY(NativeAccount::acceptedToken(QJsonDocument(wrong).toJson()).isEmpty());
        wrong               = QJsonDocument::fromJson(tokenBody()).object();
        wrong["token_type"] = "other";
        QVERIFY(NativeAccount::acceptedToken(QJsonDocument(wrong).toJson()).isEmpty());
        wrong["token_type"]   = "Bearer";
        wrong["access_token"] = "bad\n";
        QVERIFY(NativeAccount::acceptedToken(QJsonDocument(wrong).toJson()).isEmpty());
        Manager     manager;
        TestAccount account(&manager, [](const QUrl &) { return false; });
        QSignalSpy  state(&account, &NativeAccount::stateChanged);
        account.authorize(QUrl("https://example.invalid/client"));
        QVERIFY(!account.connected());
        QVERIFY(!state.isEmpty());
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        QVERIFY(!account.connected());
        account.disconnectAccount();
        account.disconnectAccount();
        client.resize(0);
        client.seek(0);
        client.write("{}");
        client.flush();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        QVERIFY(!account.pending());
        QCOMPARE(manager.calls, 0);
    }

    void nativeConsentAndCancellation() {
        Manager        manager;
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QUrl        url;
        TestAccount account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QSignalSpy  authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        QCOMPARE(url.scheme(), QStringLiteral("https"));
        callback(url, "code=synthetic", false);
        QTest::qWait(30);
        QCOMPARE(manager.calls, 0);
        callback(url, "code=synthetic%2Bcode");
        QTRY_COMPARE(authorized.count(), 1);
        QVERIFY(manager.lastForm.contains("code=synthetic%2Bcode"));
        QVERIFY(account.connected());
        QCOMPARE(account.token(), QByteArray("synthetic.token"));
        account.disconnectAccount();
        QVERIFY(!account.connected());
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "error=access_denied");
        QTest::qWait(30);
        QVERIFY(!account.connected());
        auto invalidExpiry          = QJsonDocument::fromJson(tokenBody()).object();
        invalidExpiry["expires_in"] = 0;
        manager.body                = QJsonDocument(invalidExpiry).toJson();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.calls, 2);
        QTest::qWait(30);
        QVERIFY(!account.connected());
        manager.body = "{}";
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.calls, 3);
        QTest::qWait(30);
        QVERIFY(!account.connected());
    }

    void linkedProfileIsRequiredBeforeConnected() {
        Manager manager;
        manager.identityDelay = 10000;
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        QVERIFY(account.pending());
        QVERIFY(!account.connected());
        QVERIFY(account.token().isEmpty());
        QCOMPARE(authorized.count(), 0);
        QVERIFY(manager.identityReply);
        manager.identityReply->deliver();
        QTRY_COMPARE(authorized.count(), 1);
        QVERIFY(account.connected());
        QVERIFY(!account.pending());
        QCOMPARE(manager.calls, 1);
    }

    void invalidIdentity_data() {
        QTest::addColumn<int>("status");
        QTest::addColumn<QByteArray>("body");
        QTest::addColumn<QString>("message");
        QTest::newRow("unlinked")
            << 400 << QByteArray("{\"error\":{\"details\":[{\"reason\":\"ACCOUNT_NOT_LINKED\"}]}}")
            << QString("Link this personal account");
        for (const int status : {401, 403, 500, 302})
            QTest::newRow(qPrintable(QString::number(status)))
                << status << QByteArray("{}") << QString("could not be verified");
        for (const auto &body :
             {QByteArray("{}"), QByteArray("not-json"), QByteArray("{\"healthUserId\":\"bad/id\"}"),
              QByteArray("{\"healthUserId\":\"") + QByteArray(64, 'x') + "\"}"})
            QTest::newRow(body.constData()) << 200 << body << QString("could not be verified");
        QTest::newRow("size-limit") << 200 << QByteArray(16385, 'x') << QString("safe limit");
    }

    void invalidIdentity() {
        QFETCH(int, status);
        QFETCH(QByteArray, body);
        QFETCH(QString, message);
        Manager manager;
        manager.identityStatus = status;
        manager.identity       = body;
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(!account.pending());
        QCOMPARE(manager.identityCalls, status == 500 ? 2 : 1);
        QVERIFY(!account.connected());
        QVERIFY(account.token().isEmpty());
        QCOMPARE(authorized.count(), 0);
        QVERIFY(state.last().first().toString().contains(message));
    }

    void identityDiagnostics_data() {
        QTest::addColumn<int>("status");
        QTest::addColumn<int>("networkError");
        QTest::addColumn<QByteArray>("body");
        QTest::addColumn<QString>("message");
        QTest::newRow("service-disabled")
            << 403 << 0
            << QByteArray("{\"error\":{\"message\":\"synthetic-private-owner\",\"details\":[{"
                          "\"reason\":\"SERVICE_DISABLED\",\"metadata\":{\"account\":\"synthetic-"
                          "private-owner\"}}]}}")
            << QString("HTTP 403 · SERVICE_DISABLED");
        QTest::newRow("unknown-reason-redacted")
            << 403 << 0
            << QByteArray(
                   "{\"error\":{\"message\":\"synthetic-private-owner\",\"details\":[{\"reason\":"
                   "\"synthetic-private-owner\"}],\"status\":\"PERMISSION_DENIED\"}}")
            << QString("HTTP 403 · PERMISSION_DENIED");
        QTest::newRow("unknown-status-redacted")
            << 403 << 0 << QByteArray("{\"error\":{\"status\":\"synthetic-private-owner\"}}")
            << QString("HTTP 403");
        QTest::newRow("rate-limited")
            << 429 << 0 << QByteArray("{\"error\":{\"status\":\"RESOURCE_EXHAUSTED\"}}")
            << QString("HTTP 429 · RESOURCE_EXHAUSTED");
        QTest::newRow("tls") << 0 << int(QNetworkReply::SslHandshakeFailedError) << QByteArray("{}")
                             << QString("TLS certificate/handshake failed");
        QTest::newRow("dns") << 0 << int(QNetworkReply::HostNotFoundError) << QByteArray("{}")
                             << QString("could not be resolved");
        QTest::newRow("timeout") << 0 << int(QNetworkReply::TimeoutError) << QByteArray("{}")
                                 << QString("request timed out");
        QTest::newRow("temporary-network")
            << 0 << int(QNetworkReply::TemporaryNetworkFailureError) << QByteArray("{}")
            << QString("Temporary network failure");
        QTest::newRow("refused") << 0 << int(QNetworkReply::ConnectionRefusedError)
                                 << QByteArray("{}") << QString("Network error 1");
        QTest::newRow("missing-status")
            << 0 << 0 << QByteArray("{}") << QString("Missing HTTP status");
        QTest::newRow("invalid-json")
            << 200 << 0 << QByteArray("not-json") << QString("Invalid JSON response");
        QTest::newRow("invalid-identity")
            << 200 << 0 << QByteArray("{}") << QString("Invalid identity response");
    }

    void identityDiagnostics() {
        QFETCH(int, status);
        QFETCH(int, networkError);
        QFETCH(QByteArray, body);
        QFETCH(QString, message);
        Manager manager;
        manager.identityStatus = status;
        manager.identity       = body;
        manager.identityError  = QNetworkReply::NetworkError(networkError);
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(!account.pending());
        QVERIFY(state.last().first().toString().contains(message));
        QVERIFY(!state.last().first().toString().contains("synthetic-private"));
        QVERIFY(!account.connected() && account.token().isEmpty());
        QCOMPARE(authorized.count(), 0);
        QCOMPARE(manager.identityCalls,
                 networkError == QNetworkReply::TimeoutError ||
                         networkError == QNetworkReply::TemporaryNetworkFailureError ?
                     2 :
                     1);
    }

    void transientIdentityRetriesOnceWithoutNewConsent() {
        Manager manager;
        manager.identityStatuses = {503, 200};
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        QVERIFY(!account.connected() && account.token().isEmpty());
        QTRY_VERIFY(state.last().first().toString().contains("Retrying verification once"));
        QVERIFY(account.pending());
        QTRY_VERIFY(account.connected());
        QCOMPARE(manager.identityCalls, 2);
        QCOMPARE(manager.calls, 1);
        QCOMPARE(authorized.count(), 1);
        QVERIFY(!account.pending());
    }

    void disconnectCancelsQueuedVerificationRetry() {
        Manager manager;
        manager.identityStatus = 503;
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(state.last().first().toString().contains("Retrying verification once"));
        account.disconnectAccount();
        QTest::qWait(550);
        QCOMPARE(manager.identityCalls, 1);
        QVERIFY(!account.pending() && !account.connected() && account.token().isEmpty());
    }

    void retryAfterPreventsImmediateRetry() {
        Manager manager;
        manager.identityStatus     = 503;
        manager.identityRetryAfter = "30";
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(!account.pending());
        QCOMPARE(manager.identityCalls, 1);
        QVERIFY(!account.connected() && account.token().isEmpty());
    }

    void tokenEndpointFailureIsSeparateAndNeverRetried() {
        Manager manager;
        manager.tokenStatus = 400;
        manager.body =
            "{\"error\":\"invalid_grant\",\"error_description\":\"synthetic-private-owner\"}";
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(!account.pending());
        QVERIFY(state.last().first().toString().contains(
            "Authorization failed · HTTP 400 · invalid_grant"));
        QVERIFY(!state.last().first().toString().contains("synthetic-private"));
        QCOMPARE(manager.calls, 1);
        QCOMPARE(manager.identityCalls, 0);
        QVERIFY(!account.connected() && account.token().isEmpty());
        manager.tokenStatus = 0;
        manager.body        = tokenBody();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(!account.pending());
        QVERIFY(state.last().first().toString().contains("Missing HTTP status"));
        QCOMPARE(manager.calls, 2);
        QCOMPARE(manager.identityCalls, 0);
        QVERIFY(!account.connected() && account.token().isEmpty());
    }

    void disconnectOrExpiryDiscardsPendingIdentity_data() {
        QTest::addColumn<bool>("expire");
        QTest::newRow("disconnect") << false;
        QTest::newRow("expiry") << true;
    }

    void disconnectOrExpiryDiscardsPendingIdentity() {
        QFETCH(bool, expire);
        Manager manager;
        manager.identityDelay = 10000;
        if (expire) {
            auto token          = QJsonDocument::fromJson(tokenBody()).object();
            token["expires_in"] = 1;
            manager.body        = QJsonDocument(token).toJson();
        }
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        if (!expire)
            account.disconnectAccount();
        QTRY_VERIFY(!account.pending());
        QVERIFY(!manager.identityReply || manager.identityReply->isFinished());
        if (manager.identityReply)
            manager.identityReply->deliver();
        QVERIFY(!account.connected());
        QVERIFY(account.token().isEmpty());
        QCOMPARE(authorized.count(), 0);
    }
    void identityUsesBoundedFreshHttpsRequests() {
        Manager manager;
        manager.identityStatuses = {503, 200};
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_VERIFY(account.connected());
        QCOMPARE(manager.identityRequests.size(), 2);
        for (const auto &request : manager.identityRequests) {
            QCOMPARE(request.url().scheme(), QStringLiteral("https"));
            QVERIFY(!request.attribute(QNetworkRequest::Http2AllowedAttribute).toBool());
            QCOMPARE(request.rawHeader("Connection"), QByteArray("close"));
            QCOMPARE(request.transferTimeout(), 30000);
            QCOMPARE(request.attribute(QNetworkRequest::RedirectPolicyAttribute).toInt(),
                     int(QNetworkRequest::ManualRedirectPolicy));
            QVERIFY(request.sslConfiguration().peerVerifyMode() != QSslSocket::VerifyNone);
        }
        QCOMPARE(manager.tokenRequests.size(), 1);
        QCOMPARE(manager.tokenRequests.first().transferTimeout(), 15000);
        QVERIFY(!manager.tokenRequests.first()
                     .attribute(QNetworkRequest::Http2AllowedAttribute)
                     .isValid());
    }

    void identityDeadline_data() {
        QTest::addColumn<QByteArray>("signal");
        QTest::addColumn<QString>("phase");
        QTest::newRow("pending") << QByteArray{} << QString("connection pending");
        QTest::newRow("connecting")
            << QByteArray("socketStartedConnecting") << QString("connecting");
        QTest::newRow("tls") << QByteArray("encrypted") << QString("TLS ready");
        QTest::newRow("sent") << QByteArray("requestSent") << QString("request sent");
        QTest::newRow("headers") << QByteArray("metaDataChanged")
                                 << QString("response headers received");
    }

    void identityDeadline() {
        QFETCH(QByteArray, signal);
        QFETCH(QString, phase);
        Manager manager;
        manager.identityDelay = 10000;
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        for (int attempt = 1; attempt <= 2; ++attempt) {
            QTRY_COMPARE(manager.identityCalls, attempt);
            auto reply = manager.identityReply;
            QVERIFY(reply);
            auto timer = reply->findChild<QTimer *>("identityRequestDeadline");
            QVERIFY(timer);
            QVERIFY(timer->isActive());
            QCOMPARE(timer->interval(), 30000);
            if (!signal.isEmpty())
                QVERIFY(QMetaObject::invokeMethod(reply, signal.constData(), Qt::DirectConnection));
            QVERIFY(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
            QVERIFY(!timer->isActive() && reply->isFinished());
            QVERIFY(!account.connected() && account.token().isEmpty());
        }
        QTRY_VERIFY(!account.pending());
        const auto caption = state.last().first().toString();
        QVERIFY(caption.contains("Google request timed out"));
        QVERIFY(caption.contains(phase));
        QVERIFY(caption.contains("attempt 2/2"));
        QVERIFY(!caption.contains("synthetic"));
        QCOMPARE(authorized.count(), 0);
        QCOMPARE(manager.calls, 1);
    }

    void identityDeadlineRetryCanComplete() {
        Manager manager;
        manager.identityDelay = 10000;
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        auto timer = manager.identityReply->findChild<QTimer *>("identityRequestDeadline");
        QVERIFY(timer);
        QVERIFY(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
        QVERIFY(!account.connected() && account.token().isEmpty());
        QTRY_COMPARE(manager.identityCalls, 2);
        manager.identityReply->deliver();
        QTRY_VERIFY(account.connected());
        QCOMPARE(authorized.count(), 1);
        QCOMPARE(manager.calls, 1);
    }

    void identityDeadlineStopsOnDisconnectAndCapsAtExpiry() {
        Manager manager;
        manager.identityDelay = 10000;
        auto body             = QJsonDocument::fromJson(tokenBody()).object();
        body["expires_in"]    = 2;
        manager.body          = QJsonDocument(body).toJson();
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        auto reply = manager.identityReply;
        QVERIFY(reply);
        auto timer = reply->findChild<QTimer *>("identityRequestDeadline");
        QVERIFY(timer);
        QVERIFY(timer->isActive() && timer->interval() > 0 && timer->interval() <= 2000);
        account.disconnectAccount();
        QVERIFY(reply->isFinished());
        QVERIFY(!timer->isActive());
        QVERIFY(!account.pending() && !account.connected() && account.token().isEmpty());
        QTest::qWait(550);
        QCOMPARE(manager.identityCalls, 1);
    }

    void identityDeadlineDoesNotRetryDeniedOrDeferredResponses_data() {
        QTest::addColumn<int>("status");
        for (int status : {302, 400, 401, 403, 429, 503})
            QTest::newRow(qPrintable(QString::number(status))) << status;
    }

    void identityDeadlineRejectsLateCompletionBeforeTimerDelivery() {
        Manager manager;
        manager.identityDelay = 10000;
        auto body             = QJsonDocument::fromJson(tokenBody()).object();
        body["expires_in"]    = 1;
        manager.body          = QJsonDocument(body).toJson();
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        QSignalSpy authorized(&account, &NativeAccount::authorized);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        QTest::qSleep(1100); // No event delivery: the reply beats the queued timeout callback.
        manager.identityReply->deliver();
        QVERIFY(!account.pending() && !account.connected() && account.token().isEmpty());
        QCOMPARE(authorized.count(), 0);
        QCOMPARE(manager.identityCalls, 1);
        QVERIFY(state.last().first().toString().contains("Google request timed out"));
        QVERIFY(state.last().first().toString().contains("attempt 1/2"));
    }

    void identityDeadlineDoesNotRetryDeniedOrDeferredResponses() {
        QFETCH(int, status);
        Manager manager;
        manager.identityDelay  = 10000;
        manager.identityStatus = status;
        if (status == 503)
            manager.identityRetryAfter = "30";
        QUrl           url;
        TestAccount    account(&manager, [&](const QUrl &value) {
            url = value;
            return true;
        });
        QTemporaryFile client;
        QVERIFY(client.open());
        client.write("{\"installed\":{\"client_id\":\"synthetic.apps.googleusercontent.com\"}}");
        client.flush();
        QSignalSpy state(&account, &NativeAccount::stateChanged);
        account.authorize(QUrl::fromLocalFile(client.fileName()));
        callback(url, "code=synthetic");
        QTRY_COMPARE(manager.identityCalls, 1);
        auto timer = manager.identityReply->findChild<QTimer *>("identityRequestDeadline");
        QVERIFY(timer);
        QVERIFY(QMetaObject::invokeMethod(timer, "timeout", Qt::DirectConnection));
        QTRY_VERIFY(!account.pending());
        QCOMPARE(manager.identityCalls, 1);
        QVERIFY(!account.connected() && account.token().isEmpty());
        QVERIFY(state.last().first().toString().contains(QStringLiteral("HTTP %1").arg(status)));
    }
};
QTEST_GUILESS_MAIN(NativeAccountTest)
#include "native_account_test.moc"
