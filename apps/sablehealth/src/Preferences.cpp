// SPDX-License-Identifier: Apache-2.0
#include "Preferences.h"
#include "Core.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QStandardPaths>
#include <QStringList>

namespace Preferences {
    namespace {
        constexpr auto PrivateFile   = QFileDevice::ReadOwner | QFileDevice::WriteOwner;
        constexpr auto PrivateFolder = PrivateFile | QFileDevice::ExeOwner;
        Result         invalid() {
            return {{}, QStringLiteral("Saved layout could not be read · Defaults in use")};
        }
    }

    State::State() {
        for (int i = 0; i < 4; ++i) {
            widgets.append(sh_default_widget(i));
            styles.append(sh_style_default(i));
        }
    }

    QString path() {
        return QDir(QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation))
            .filePath(QStringLiteral("preferences.json"));
    }

    bool valid(const State &state) {
        if (!QList<int>{0, 2000, 4000, 6000, 8000, 10000, 12000, 15000}.contains(state.stepGoal) ||
            !QStringList{"System", "Light", "Dark"}.contains(state.appearance) ||
            state.widgets.size() != 4 || state.styles.size() != 4)
            return false;
        int ids[4]{};
        for (int i = 0; i < 4; ++i) {
            for (const auto &value : {state.widgets[i], state.styles[i]})
                if (value.isNull() || value.typeId() == QMetaType::QString ||
                    value.typeId() == QMetaType::Bool)
                    return false;
            bool ok = false, styleOk = false;
            ids[i]           = state.widgets[i].toInt(&ok);
            const auto style = state.styles[i].toInt(&styleOk);
            if (!ok || !styleOk || state.widgets[i].toDouble() != ids[i] ||
                state.styles[i].toDouble() != style || !sh_style_valid(ids[i], style))
                return false;
        }
        return sh_selection_valid(ids[0], ids[1], ids[2], ids[3]);
    }

    Result load(const QString &file) {
        const QFileInfo info(file);
        if (!info.exists() && !info.isSymLink())
            return {};
        if (info.isSymLink() || !info.isFile() || info.size() > 8192)
            return invalid();
        QFile input(file);
        if (!input.open(QIODevice::ReadOnly))
            return invalid();
        const auto bytes = input.read(8193);
        if (bytes.size() > 8192 || !input.atEnd())
            return invalid();
        const auto doc = QJsonDocument::fromJson(bytes);
        if (!doc.isObject())
            return invalid();
        const auto object  = doc.object();
        const bool legacy  = object.value("schema") == 1 && object.size() == 4;
        const bool current = object.value("schema") == 2 && object.size() == 5 &&
            object.value("stepGoal").isDouble() &&
            object.value("stepGoal").toDouble() == object.value("stepGoal").toInt(-1);
        if ((!legacy && !current) || !object.value("appearance").isString() ||
            !object.value("widgets").isArray() || !object.value("styles").isArray())
            return invalid();
        State state;
        state.appearance = object.value("appearance").toString();
        if (current)
            state.stepGoal = object.value("stepGoal").toInt(-1);
        state.widgets = object.value("widgets").toArray().toVariantList();
        state.styles  = object.value("styles").toArray().toVariantList();
        return valid(state) ? Result{state, {}} : invalid();
    }

    bool save(const QString &file, const State &state) {
        if (!valid(state) || !QDir::isAbsolutePath(file))
            return false;
        const QFileInfo target(file);
        const auto      folder = target.absolutePath();
        if (target.isSymLink() || (target.exists() && !target.isFile()) ||
            QFileInfo(folder).isSymLink())
            return false;
        if (!QDir().mkpath(folder) || !QFile::setPermissions(folder, PrivateFolder))
            return false;
        QSaveFile output(file);
        output.setDirectWriteFallback(false);
        if (!output.open(QIODevice::WriteOnly) || !output.setPermissions(PrivateFile))
            return false;
        const auto bytes =
            QJsonDocument(QJsonObject{{"schema", 2},
                                      {"appearance", state.appearance},
                                      {"stepGoal", state.stepGoal},
                                      {"widgets", QJsonArray::fromVariantList(state.widgets)},
                                      {"styles", QJsonArray::fromVariantList(state.styles)}})
                .toJson(QJsonDocument::Compact);
        return output.write(bytes) == bytes.size() && output.commit();
    }
}
