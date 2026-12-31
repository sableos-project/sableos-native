// SPDX-License-Identifier: Apache-2.0
#pragma once
#include "GoogleHealth.h"
// Synthetic records only in the test executable; no product demonstration mode.
inline GoogleHealth::SleepTimeline timelineFixture() {
    return {5 * 3600000LL,
            "2026-12-24 23:00:00",
            "2026-12-25 04:00:00",
            {{"LIGHT", 0, 3600000, "2026-12-24 23:00:00", "2026-12-25 00:00:00"},
             {"DEEP", 3600000, 3600000, "2026-12-25 00:00:00", "2026-12-25 01:00:00"},
             {"AWAKE", 7200000, 600000, "2026-12-25 01:00:00", "2026-12-25 01:10:00"},
             {"REM", 10800000, 3600000, "2026-12-25 02:00:00", "2026-12-25 03:00:00"},
             {"LIGHT", 14400000, 3600000, "2026-12-25 03:00:00", "2026-12-25 04:00:00"}}};
}
inline GoogleHealth::Summary liveFixture() {
    using GoogleHealth::Status;
    GoogleHealth::Summary summary{QDate::currentDate(),
                                  {{0, {Status::Available, 1200}},
                                   {1, {Status::Available, 70}},
                                   {2, {Status::Available, 480}},
                                   {4, {Status::Available, 62}},
                                   {5, {Status::Available, 30}},
                                   {6, {Status::Available, 12}},
                                   {7, {Status::Available, 125}},
                                   {8, {Status::Available, 1800}}}};
    summary.history.insert(0, {100, 200, 0, 300, 250, 400, 500});
    summary.history.insert(1, {60, 62, 61, 63, 61, 62, 60});
    summary.stageTotals = {{"AWAKE", 20}, {"LIGHT", 300}, {"DEEP", 80}, {"REM", 100}};
    summary.descriptions.insert(3,
                                QStringLiteral("Awake 20m · Light 5h · Deep 1h 20m · REM 1h 40m"));
    summary.range.query = {0, 7, true};
    summary.range.end   = summary.date;
    for (int i = 0; i < 7; ++i)
        summary.range.points.append(
            {summary.date.addDays(i - 6), {Status::Available, summary.history[0][i]}});
    return summary;
}
