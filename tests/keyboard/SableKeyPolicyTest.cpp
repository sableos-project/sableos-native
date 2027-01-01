// SPDX-License-Identifier: Apache-2.0
#include "../../shell/src/wayland/sablekeypolicy.h"
#include <cstdlib>
#include <iostream>

using SableKeys::Action;
using SableKeys::Context;
using SableKeys::Router;
using SableKeys::scan;

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            std::cerr << "Failed line " << __LINE__ << ": " #condition "\n";                       \
            return EXIT_FAILURE;                                                                   \
        }                                                                                          \
    } while (false)

int main() {
    constexpr Context app{false, false, false}, field{false, true, false}, home{true, false, false},
        blockedHome{true, true, true};
    Router         r;
    const unsigned letters[] = {16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 30, 31, 32,
                                33, 34, 35, 36, 37, 38, 44, 45, 46, 47, 48, 49, 50};
    for (auto c : {app, field, blockedHome}) {
        for (const auto evdev : letters) {
            CHECK(r.event(scan(evdev), true, false, c) == Action::Pass);
            CHECK(r.event(scan(evdev), true, true, c) == Action::Pass);
            CHECK(r.event(scan(evdev), false, false, c) == Action::Pass);
        }
        CHECK(r.event(SableKeys::LeftAlt, true, false, c) == Action::Pass);
        for (unsigned code : {2u, 17u, 18u, 19u, 28u, 57u, 105u, 106u}) {
            CHECK(r.event(scan(code), true, false, c) == Action::Pass);
            CHECK(r.event(scan(code), false, false, c) == Action::Pass);
        }
        CHECK(r.event(SableKeys::LeftAlt, false, false, c) == Action::Pass);
    }
    // Escape, Backspace, Enter and a translated printable key are not the system Back key.
    for (unsigned evdev : {1u, 14u, 28u, 30u, 53u, 57u, 111u}) {
        CHECK(r.event(scan(evdev), true, false, field) == Action::Pass);
        CHECK(r.event(scan(evdev), false, false, field) == Action::Pass);
    }
    CHECK(r.event(scan(158), true, false, field) == Action::Consume);
    CHECK(r.event(scan(158), true, true, field) == Action::Consume);
    CHECK(r.event(scan(158), false, false, field) == Action::Back);
    CHECK(r.event(scan(158), false, false, field) == Action::Pass);
    CHECK(r.event(SableKeys::LeftAlt, true, false, home) == Action::Pass);
    CHECK(r.event(scan(57), true, false, home) == Action::Command);
    r.contextChanged();
    CHECK(r.event(scan(57), false, false, field) == Action::Consume);
    CHECK(r.event(scan(17), true, false, field) == Action::Pass);
    CHECK(r.event(scan(17), false, false, field) == Action::Pass);
    CHECK(r.event(SableKeys::LeftAlt, false, false, field) == Action::Pass);
    CHECK(!SableKeys::fnChordKey(0));
    CHECK(!SableKeys::fnChordKey(SableKeys::Fn));
    CHECK(SableKeys::fnChordKey(scan(30)));
    CHECK(SableKeys::fnChordKey(SableKeys::RightAlt));
    CHECK(!SableKeys::fnChordKey(9999));
    constexpr Context fnApp{false, true, true};
    for (const auto evdev : letters) {
        CHECK(r.event(scan(evdev), true, false, fnApp) == Action::Pass);
        CHECK(r.event(scan(evdev), false, false, fnApp) == Action::Pass);
    }
    constexpr Context fnHome{true, false, true};
    CHECK(r.event(scan(17), true, false, fnHome) == Action::Quick1);
    CHECK(r.event(scan(17), true, true, fnHome) == Action::Consume);
    CHECK(r.event(scan(17), false, false, app) == Action::Consume);
    CHECK(r.event(scan(18), true, false, fnHome) == Action::Quick2);
    CHECK(r.event(scan(18), false, false, app) == Action::Consume);
    CHECK(r.event(scan(19), true, false, fnHome) == Action::Quick3);
    CHECK(r.event(scan(19), false, false, app) == Action::Consume);
    CHECK(r.event(scan(105), true, false, fnHome) == Action::PageLeft);
    CHECK(r.event(scan(105), false, false, app) == Action::Consume);
    CHECK(r.event(scan(106), true, false, fnHome) == Action::PageRight);
    CHECK(r.event(scan(106), false, false, app) == Action::Consume);
    CHECK(r.event(scan(139), true, false, home) == Action::Consume);
    r.contextChanged();
    CHECK(r.event(scan(139), false, false, field) == Action::Consume);
    CHECK(r.event(0, true, false, field) == Action::Pass);
    CHECK(r.event(9999, true, false, home) == Action::Pass);
    std::cout << "PASS: physical letters, Alt text, dedicated Back, Home-only shortcuts and "
                 "release ownership\n";
}
