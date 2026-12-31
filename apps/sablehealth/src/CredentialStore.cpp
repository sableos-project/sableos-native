// SPDX-License-Identifier: Apache-2.0
#include "CredentialStore.h"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QDBusVariant>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>
#include <QVariantMap>

QDBusArgument &operator<<(QDBusArgument &argument, const KeyringSecret &secret) {
    argument.beginStructure();
    argument << secret.session << secret.parameters << secret.value << secret.contentType;
    argument.endStructure();
    return argument;
}
const QDBusArgument &operator>>(const QDBusArgument &argument, KeyringSecret &secret) {
    argument.beginStructure();
    argument >> secret.session >> secret.parameters >> secret.value >> secret.contentType;
    argument.endStructure();
    return argument;
}

namespace {
    using Status                         = CredentialStore::Status;
    using Result                         = CredentialStore::Result;
    const QString                Service = QStringLiteral("org.freedesktop.secrets");
    const QString                Root    = QStringLiteral("/org/freedesktop/secrets");
    const QString                Api     = QStringLiteral("org.freedesktop.Secret.");
    const QMap<QString, QString> Attributes{{"application", "org.sableos.SableHealth"},
                                            {"purpose", "google-health-readonly-v1"}};

    QDBusMessage call(const QString &path, const QString &interface, const QString &method,
                      const QVariantList &args = {}) {
        auto message = QDBusMessage::createMethodCall(Service, path, interface, method);
        message.setArguments(args);
        return QDBusConnection::sessionBus().call(message, QDBus::Block, 2000);
    }
    bool reply(const QDBusMessage &message, const QString &signature) {
        return message.type() == QDBusMessage::ReplyMessage && message.signature() == signature;
    }
    // Some Secret Service implementations normalize a stored JSON MIME type to
    // plain text. Allow only the observed family with no charset or UTF-8.
    bool plainTextType(const QString &type) {
        if (type.size() > 64)
            return false;
        const auto fields = type.split(';');
        if (fields.first().trimmed().compare("text/plain", Qt::CaseInsensitive) != 0)
            return false;
        if (fields.size() == 1)
            return true;
        if (fields.size() != 2)
            return false;
        const auto parameter = fields[1].split('=');
        if (parameter.size() != 2 ||
            parameter[0].trimmed().compare("charset", Qt::CaseInsensitive) != 0)
            return false;
        const auto charset = parameter[1].trimmed();
        return charset.compare("utf-8", Qt::CaseInsensitive) == 0 ||
            charset.compare("\"utf-8\"", Qt::CaseInsensitive) == 0;
    }
    bool readableType(const KeyringSecret &secret) {
        // NativeAccount still validates the exact credential schema and scopes.
        return secret.contentType == "application/json" ||
            (plainTextType(secret.contentType) && QJsonDocument::fromJson(secret.value).isObject());
    }
    struct Session {
        QDBusObjectPath path{QStringLiteral("/")};
        bool            open() {
            const auto message = call(Root, Api + "Service", "OpenSession",
                                      {"plain", QVariant::fromValue(QDBusVariant(QString{}))});
            if (!reply(message, "vo"))
                return false;
            path = qdbus_cast<QDBusObjectPath>(message.arguments()[1]);
            return path.path() != "/";
        }
        ~Session() {
            if (path.path() != "/")
                call(path.path(), Api + "Session", "Close");
        }
    };
    struct Items {
        Status                 status;
        QList<QDBusObjectPath> paths;
    };
    Items items() {
        const auto message =
            call(Root, Api + "Service", "SearchItems", {QVariant::fromValue(Attributes)});
        if (!reply(message, "aoao"))
            return {Status::Unavailable, {}};
        const auto locked   = qdbus_cast<QList<QDBusObjectPath>>(message.arguments()[1]);
        const auto unlocked = qdbus_cast<QList<QDBusObjectPath>>(message.arguments()[0]);
        if (!locked.isEmpty())
            return {Status::Locked, {}};
        if (unlocked.size() > 1)
            return {Status::Invalid, {}};
        return {Status::Ready, unlocked};
    }
    std::pair<Status, QDBusObjectPath> collection() {
        const QDBusObjectPath none(QStringLiteral("/"));
        const auto            alias = call(Root, Api + "Service", "ReadAlias", {"default"});
        if (!reply(alias, "o"))
            return {Status::Unavailable, none};
        const auto path = qdbus_cast<QDBusObjectPath>(alias.arguments()[0]);
        if (path.path() == "/")
            return {Status::Unavailable, none};
        const auto locked = call(path.path(), "org.freedesktop.DBus.Properties", "Get",
                                 {Api + "Collection", "Locked"});
        if (!reply(locked, "v"))
            return {Status::Unavailable, none};
        const auto value = qdbus_cast<QDBusVariant>(locked.arguments()[0]).variant();
        if (value.metaType().id() != QMetaType::Bool)
            return {Status::Invalid, none};
        return {value.toBool() ? Status::Locked : Status::Ready, path};
    }
}

SecretServiceStore::SecretServiceStore(QString policyFile)
    : m_policy(policyFile.isEmpty() ? defaultPolicyFile() : std::move(policyFile)) {
    qDBusRegisterMetaType<KeyringSecret>();
    qDBusRegisterMetaType<QMap<QString, QString>>();
    qDBusRegisterMetaType<QList<QDBusObjectPath>>();
}
QString SecretServiceStore::defaultPolicyFile() {
    return QDir(QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation))
        .filePath(QStringLiteral("google-connection-policy"));
}
bool SecretServiceStore::enabled() const {
    const QFileInfo info(m_policy);
    if (info.isSymLink() || !info.isFile() || info.size() != 2 ||
        QFileInfo(info.absolutePath()).isSymLink())
        return false;
    QFile file(m_policy);
    return file.open(QIODevice::ReadOnly) && file.read(3) == "1\n";
}
bool SecretServiceStore::setEnabled(bool enabled) const {
    const QFileInfo info(m_policy);
    const auto      folder = info.absolutePath();
    if (!QDir::isAbsolutePath(m_policy) || info.isSymLink() || (info.exists() && !info.isFile()) ||
        QFileInfo(folder).isSymLink())
        return false;
    if (!QDir().mkpath(folder) ||
        !QFile::setPermissions(
            folder, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner))
        return false;
    QSaveFile file(m_policy);
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) ||
        !file.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner))
        return false;
    const QByteArray bytes = enabled ? "1\n" : "0\n";
    return file.write(bytes) == bytes.size() && file.commit();
}
Result SecretServiceStore::probe() {
    return {collection().first, {}};
}
Result SecretServiceStore::load() {
    if (!enabled())
        return {Status::Missing, {}};
    const auto found = items();
    if (found.status != Status::Ready)
        return {found.status, {}};
    if (found.paths.isEmpty())
        return {Status::Missing, {}};
    Session session;
    if (!session.open())
        return {};
    const auto message = call(found.paths.first().path(), Api + "Item", "GetSecret",
                              {QVariant::fromValue(session.path)});
    if (!reply(message, "(oayays)"))
        return {};
    auto secret = qdbus_cast<KeyringSecret>(message.arguments()[0]);
    if (secret.session != session.path || !secret.parameters.isEmpty() || secret.value.isEmpty() ||
        secret.value.size() > 8192 || !readableType(secret))
        return {Status::Invalid, {}};
    return {Status::Ready, secret.value};
}
Result SecretServiceStore::save(const QByteArray &value) {
    if (value.isEmpty() || value.size() > 8192)
        return {Status::Invalid, {}};
    const auto target = collection();
    if (target.first != Status::Ready)
        return {target.first, {}};
    const auto found = items();
    if (found.status != Status::Ready)
        return {found.status, {}};
    Session session;
    if (!session.open())
        return {};
    const QVariantMap   properties{{Api + "Item.Label", "Sable Health Google connection"},
                                   {Api + "Item.Attributes", QVariant::fromValue(Attributes)}};
    const KeyringSecret secret{session.path, {}, value, QStringLiteral("application/json")};
    const auto          message = call(target.second.path(), Api + "Collection", "CreateItem",
                                       {properties, QVariant::fromValue(secret), true});
    if (!reply(message, "oo"))
        return {};
    if (qdbus_cast<QDBusObjectPath>(message.arguments()[1]).path() != "/")
        return {Status::Locked, {}};
    if (qdbus_cast<QDBusObjectPath>(message.arguments()[0]).path() == "/")
        return {Status::Invalid, {}};
    return {setEnabled(true) ? Status::Ready : Status::Unavailable, {}};
}
Result SecretServiceStore::remove() {
    const bool disabled = setEnabled(false);
    const auto found    = items();
    if (found.status != Status::Ready)
        return {disabled ? Status::CleanupPending : Status::Unavailable, {}};
    for (const auto &path : found.paths) {
        const auto message = call(path.path(), Api + "Item", "Delete");
        if (!reply(message, "o") ||
            qdbus_cast<QDBusObjectPath>(message.arguments()[0]).path() != "/")
            return {disabled ? Status::CleanupPending : Status::Unavailable, {}};
    }
    return {Status::Ready, {}};
}
