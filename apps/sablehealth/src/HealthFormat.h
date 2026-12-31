// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "GoogleHealth.h"
namespace HealthFormat {
    QString value(int id, qint64 value);
    QString variations(int id, const GoogleHealth::Metric &metric);
}
