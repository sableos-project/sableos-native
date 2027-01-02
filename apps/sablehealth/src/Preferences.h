// SPDX-License-Identifier: Apache-2.0
#pragma once
#include <QString>
#include <QVariantList>

namespace Preferences {
    struct State {
        QString appearance = QStringLiteral("System");
        State();
        int          stepGoal = 0;
        QVariantList widgets;
        QVariantList styles;
    };
    struct Result {
        State   state;
        QString status;
    };
    QString path();
    bool    valid(const State &state);
    Result  load(const QString &file);
    bool    save(const QString &file, const State &state);
}
