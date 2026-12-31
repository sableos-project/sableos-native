// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <QByteArray>
#include <QDBusArgument>
#include <QDBusObjectPath>
#include <QMetaType>
#include <QString>
#include <memory>

struct KeyringSecret {
    QDBusObjectPath session;
    QByteArray      parameters, value;
    QString         contentType;
};
Q_DECLARE_METATYPE(KeyringSecret)
QDBusArgument       &operator<<(QDBusArgument &argument, const KeyringSecret &secret);
const QDBusArgument &operator>>(const QDBusArgument &argument, KeyringSecret &secret);

class CredentialStore {
  public:
    enum class Status {
        Ready,
        Missing,
        Locked,
        Unavailable,
        Invalid,
        CleanupPending
    };
    struct Result {
        Status     status = Status::Unavailable;
        QByteArray value;
    };
    virtual ~CredentialStore()                   = default;
    virtual Result probe()                       = 0;
    virtual Result load()                        = 0;
    virtual Result save(const QByteArray &value) = 0;
    virtual Result remove()                      = 0;
};

// Secret Service owns the credential. The local file contains only opt-in state.
class SecretServiceStore final : public CredentialStore {
  public:
    explicit SecretServiceStore(QString policyFile = {});
    Result         probe() override;
    Result         load() override;
    Result         save(const QByteArray &value) override;
    Result         remove() override;
    static QString defaultPolicyFile();

  private:
    QString m_policy;
    bool    enabled() const;
    bool    setEnabled(bool enabled) const;
};
