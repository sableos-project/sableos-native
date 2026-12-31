// SPDX-License-Identifier: Apache-2.0
#include "HealthFormat.h"
namespace HealthFormat {
    QString value(int id, qint64 value) {
        switch (id) {
            case 1:
            case 4: return QStringLiteral("%1 bpm").arg(value);
            case 2: return QStringLiteral("%1h %2m").arg(value / 60).arg(value % 60);
            case 5: return QStringLiteral("%1 ms").arg(value);
            case 6: return QStringLiteral("%1 min").arg(value);
            case 8: return QStringLiteral("%1 kcal").arg(value);
            case 11: return QStringLiteral("%1 /min").arg(value);
            case 12: return QStringLiteral("%1%").arg(value);
            case 13: return QStringLiteral("%1 °F").arg((value - 10000) * 9.0 / 500.0, 0, 'f', 2);
            case 15: return QStringLiteral("%1 mL/kg/min").arg(value);
            case 7: return QStringLiteral("%1 mi").arg(value / 100.0, 0, 'f', 2);
            default: return QString::number(value);
        }
    }

    QString variations(int id, const GoogleHealth::Metric &metric) {
        QStringList values;
        for (qsizetype i = 0; i < qMin(qsizetype(4), metric.readings.size()); ++i)
            values.append(value(id, metric.readings[i]));
        if (values.isEmpty())
            return QString::fromUtf8("—");
        auto text = values.join(QStringLiteral(" · "));
        if (metric.readings.size() > 4)
            text += QStringLiteral("\n+%1 more variations").arg(metric.readings.size() - 4);
        return text;
    }

}
