// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <QObject>
#include <QNetworkAccessManager>
#include <QPointer>
#include <QTcpServer>
#include <QTimer>
#include <QUrl>
#include <QThreadPool>
#include "CredentialStore.h"
#include <functional>

class QNetworkReply;

// Qt platform adapter. Credentials never enter QML, logs or ordinary files.
class NativeAccount : public QObject {
    Q_OBJECT
  public:
    using Browser = std::function<bool(const QUrl &)>;
    explicit NativeAccount(QObject *parent = nullptr);
    NativeAccount(QNetworkAccessManager *network, Browser browser, QObject *parent = nullptr,
                  std::shared_ptr<CredentialStore> store = {});
    ~NativeAccount() override;
    void authorize(const QUrl &clientFile);
    void disconnectAccount(QString reason = {});
    void endSession();
    void restore();
    void refreshAccess();
    void setPreserveSavedConnection(bool preserve) {
        m_preserveSavedConnection = preserve;
    }
    bool remembered() const {
        return m_remembered;
    }
    QByteArray         token() const;
    bool               connected() const;
    bool               pending() const;
    static QStringList scopes();
    static QByteArray  challenge(const QByteArray &verifier);
    static QByteArray  acceptedToken(const QByteArray &body);
  signals:
    void authorized();
    void stateChanged(const QString &message);

  private:
    QNetworkAccessManager *m_network;
    Browser                m_browser;
    QTcpServer             m_server;
    QTimer                 m_deadline;
    QTimer                 m_expiry;
    QTimer                 m_candidateExpiry;
    QTimer                 m_renewal;
    QByteArray             m_client, m_secret, m_state, m_verifier, m_token, m_candidate, m_refresh;
    std::shared_ptr<CredentialStore> m_store;
    QThreadPool                      m_storePool;
    bool                             m_remembered              = false;
    bool                             m_needsSave               = false;
    bool                             m_preserveSavedConnection = false;
    bool                             m_refreshing              = false;
    QString                          m_redirect;
    quint64                          m_generation       = 0;
    int                              m_identityAttempts = 0;
    QPointer<QNetworkReply>          m_identityReply;
    void                             receiveCallback();
    void                             exchange(const QByteArray &code);
    void                             beginConsent();
    void                             renew();
    void           acceptResponse(QNetworkReply *response, const QByteArray &body);
    void           promote();
    void           saveVerified();
    QByteArray     credentials() const;
    bool           loadCredentials(const QByteArray &bytes);
    void           storeCall(std::function<CredentialStore::Result(CredentialStore &)> action,
                             std::function<void(CredentialStore::Result)>              complete);
    void           checkIdentity();
    bool           retryIdentity(QNetworkReply *response, bool timedOut);
    void           readReply(QNetworkReply                                           *reply,
                             std::function<void(QNetworkReply *, const QByteArray &)> complete);
    void           fail(const QString &message);
    static QString responseMessage(QNetworkReply *reply, const QByteArray &body);
};
