// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "GoogleHealth.h"

namespace GoogleHealth::Sources {
    // Exists only inside one worker read. Resource IDs never reach QML or diagnostics.
    struct Context {
        QMap<int, QJsonObject> selected;
    };
    QMap<int, Request> plans(QDate date);
    void               remember(Context &context, int id, const QJsonObject &reconciled);
    void               read(Summary &summary, const Context &context, const Fetch &fetch);
}
