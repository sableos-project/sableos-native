// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "GoogleHealth.h"

namespace GoogleHealth::History {
    bool           valid(const HistoryQuery &query);
    QList<Request> plans(QDate end, const HistoryQuery &query);
    HistoryRange   read(QDate end, const HistoryQuery &query, const Fetch &fetch);
}
