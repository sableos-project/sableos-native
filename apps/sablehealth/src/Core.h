// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <cstdint>

// C ABI by value: no pointers to mutable storage or ownership transfer.
struct ShRangeInput {
    std::int64_t values[90];
    std::int32_t days, metric;
};
struct ShRangeStats {
    std::int64_t mean, minimum, maximum;
    std::int32_t observed, missing, held, ambiguous, current, uncertain, state, reserved;
};
static_assert(sizeof(ShRangeInput) == 728 && sizeof(ShRangeStats) == 56);
extern "C" {
ShRangeStats sh_observed_stats(ShRangeInput input);
std::int32_t sh_session_percentage(std::int64_t elapsed, std::int64_t part);
std::int32_t sh_widget_count();
const char  *sh_widget_name(std::int32_t id);
std::int32_t sh_default_widget(std::int32_t slot);
bool         sh_selection_valid(std::int32_t a, std::int32_t b, std::int32_t c, std::int32_t d);
const char  *sh_provider_field(std::int32_t id, std::int32_t field);
std::int32_t sh_provider_kind(std::int32_t id);
double sh_zone_boundary(std::int32_t maximum, std::int32_t resting, std::int32_t band, bool upper);
std::int64_t sh_summary_value(std::int32_t id, double value);
const char  *sh_source_text(std::int32_t id, std::int32_t field);
std::int32_t sh_source_limit(std::int32_t kind);
std::int32_t sh_range_option(int kind, int index);
std::int32_t sh_range_chunk_days(int id);
const char  *sh_range_unit(int id);
std::int32_t sh_range_plot(int id);
bool         sh_day_valid(int offset);
bool         sh_style_valid(int id, int style);
std::int32_t sh_style_default(int slot);
}
