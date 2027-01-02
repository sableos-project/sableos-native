// SPDX-License-Identifier: Apache-2.0
#include "../../shell/src/wayland/sablesymbols.h"

#include <cstdlib>
#include <iostream>
#include <string_view>

using SableSymbols::Action;
using SableSymbols::State;

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            std::cerr << "Failed at line " << __LINE__ << ": " #condition "\n";                    \
            return EXIT_FAILURE;                                                                   \
        }                                                                                          \
    } while (false)

int main() {
    constexpr unsigned         sym = 108;
    constexpr std::string_view expected("`~!@#$%^&*\\|/-_=+[]<>(){};");
    State                      s;
    unsigned                   index = 0;
    // All 26 physical chords must exactly match TenSeven, with no repeat or release text.
    for (unsigned row = 0; row < SableSymbols::Starts.size(); ++row) {
        for (unsigned j = 0; j < SableSymbols::Letters[row].size(); ++j) {
            unsigned code = SableSymbols::Starts[row] + j;
            CHECK(s.key(sym, true, true, false, true).action == Action::Consume);
            const auto result = s.key(code, false, true, false, true);
            CHECK(result.action == Action::Commit && result.text == expected[index++]);
            CHECK(s.key(code, false, true, true, true).action == Action::Consume);
            CHECK(s.key(code, false, false, false, true).action == Action::Consume);
            CHECK(s.key(sym, true, false, false, true).action == Action::Consume);
            CHECK(!s.visible());
        }
    }
    CHECK(index == 26);
    // Tap, choose from keyboard, close.
    CHECK(s.key(sym, true, true, false, true).action == Action::Consume);
    CHECK(s.key(sym, true, false, false, true).action == Action::Consume);
    CHECK(s.visible());
    CHECK(s.key(24, false, true, false, true).text == '`');
    CHECK(!s.visible());
    CHECK(s.key(24, false, false, false, true).action == Action::Consume);
    // Tap, choose from touch sheet.
    s.key(sym, true, true, false, true);
    s.key(sym, true, false, false, true);
    CHECK(s.select(57).text == '}');
    CHECK(!s.visible());
    // Tap, Space opens emoji. Held Space and Backspace are Tab and Escape.
    s.key(sym, true, true, false, true);
    s.key(sym, true, false, false, true);
    CHECK(s.key(SableSymbols::Space, false, true, false, true).action == Action::Emoji);
    s.key(SableSymbols::Space, false, false, false, true);
    s.key(sym, true, true, false, true);
    CHECK(s.key(SableSymbols::Space, false, true, false, true).action == Action::Tab);
    CHECK(s.key(SableSymbols::Backspace, false, true, false, true).action == Action::Escape);
    s.key(SableSymbols::Space, false, false, false, true);
    s.key(SableSymbols::Backspace, false, false, false, true);
    s.key(sym, true, false, false, true);
    // Focus loss must not leak a symbol or the matching physical key release.
    s.key(sym, true, true, false, true);
    s.cancel();
    CHECK(s.key(25, false, true, false, true).action == Action::Consume);
    CHECK(s.key(sym, true, false, false, false).action == Action::Consume);
    CHECK(s.key(25, false, false, false, false).action == Action::Consume);
    CHECK(!s.visible());
    CHECK(s.key(25, false, true, false, false).action == Action::Pass);
    CHECK(s.key(sym, true, true, false, false).action == Action::Pass);
    CHECK(s.key(sym, true, false, false, false).action == Action::Pass);
    CHECK(!s.visible());
    std::cout
        << "PASS: 26 TenSeven symbols, chord/tap, emoji, selection, focus and release ownership\n";
}
