// SPDX-License-Identifier: Apache-2.0
#include "../../shell/src/services/titan2touchpolicy.h"

#include <cstdlib>
#include <iostream>

using SableTitan2::Event;
using SableTitan2::Result;
using SableTitan2::TouchPolicy;

#define CHECK(condition)                                                                           \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            std::cerr << "Failed line " << __LINE__ << ": " #condition "\n";                       \
            return EXIT_FAILURE;                                                                   \
        }                                                                                          \
    } while (false)

struct Fixture {
    TouchPolicy policy;
    bool        allowed = true;

    explicit Fixture(bool touched = false) {
        policy.configure(0, 560, 0, 280, 56, 28, touched);
    }
    Result event(unsigned type, unsigned code, int v, std::int64_t t) {
        return policy.input(type, code, v, t, allowed);
    }
    Result frame(std::int64_t t) {
        return event(EV_SYN, SYN_REPORT, 0, t);
    }
    void select(int slot, std::int64_t t) {
        event(EV_ABS, ABS_MT_SLOT, slot, t);
    }
    Result down(std::int64_t t, int slot = 0, int id = 1) {
        event(EV_KEY, BTN_TOUCH, 1, t);
        select(slot, t);
        event(EV_ABS, ABS_MT_TRACKING_ID, id, t);
        event(EV_ABS, ABS_MT_POSITION_X, 120, t);
        event(EV_ABS, ABS_MT_POSITION_Y, 60, t);
        return frame(t);
    }
    Result move(std::int64_t t, int y = 190, int x = 120) {
        event(EV_ABS, ABS_MT_POSITION_X, x, t);
        event(EV_ABS, ABS_MT_POSITION_Y, y, t);
        return frame(t);
    }
    Result up(std::int64_t t) {
        event(EV_ABS, ABS_MT_TRACKING_ID, -1, t);
        event(EV_KEY, BTN_TOUCH, 0, t);
        return frame(t);
    }
};

int main() {
    // Every element of the positive admission contract is necessary.
    CHECK(SableTitan2::scrollAllowed(true, true, true, true, true, true, false, false));
    for (unsigned mask = 0; mask < 256; ++mask) {
        const bool allowed = SableTitan2::scrollAllowed(
            mask & 1, mask & 2, mask & 4, mask & 8, mask & 16, mask & 32, mask & 64, mask & 128);
        CHECK(allowed == (mask == 63));
    }
    CHECK(SableTitan2::blockPointer(true, false, true, false)); // queued wheel
    CHECK(!SableTitan2::blockPointer(true, false, true, true)); // admitted wheel
    CHECK(SableTitan2::blockPointer(true, false, false, true)); // never a click
    CHECK(SableTitan2::blockPointer(false, true, true, true));  // alternate path
    CHECK(SableTitan2::blockPointer(false, true, false, false));
    CHECK(!SableTitan2::blockPointer(false, false, false, false)); // touchscreen
    CHECK(SableTitan2::matches("Synaptics s1403", true));
    CHECK(!SableTitan2::matches("Synaptics s1403", false));
    CHECK(!SableTitan2::matches("TitanKey", true));
    CHECK(!SableTitan2::matches("Synaptics 57695-006", true));
    CHECK(!SableTitan2::matches("Hynitron cst92xx Touchscreen", true));
    CHECK(!SableTitan2::matches("BBQX0 trackpad", true));
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        CHECK(f.move(140).event == Event::None); // never emit while finger down
        const auto result = f.up(220);
        CHECK(result.event == Event::Scroll && result.verticalMm == 13.0);
    }
    {
        Fixture f;
        f.allowed = false; // default typing-only, active editor, or locked
        CHECK(f.down(0).event == Event::Suppressed);
        CHECK(f.move(140).event == Event::None);
        f.allowed = true; // enabling in mid-contact must not resurrect it
        CHECK(f.up(220).event == Event::None);
        CHECK(f.down(400).event == Event::Contact);
        CHECK(f.move(540).event == Event::None);
        CHECK(f.up(620).event == Event::Scroll);
    }
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        CHECK(f.move(180).event == Event::None);
        f.policy.physicalKey(400); // touch can start well before key press
        CHECK(f.up(500).event == Event::None);
        CHECK(f.down(600).event == Event::Suppressed);
        CHECK(f.up(800).event == Event::None);
        CHECK(f.down(1200).event == Event::Contact);
        CHECK(f.move(1340).event == Event::None);
        CHECK(f.up(1420).event == Event::Scroll);
    }
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        f.allowed = false; // editor acquires focus mid-swipe
        CHECK(f.move(140).event == Event::Suppressed);
        f.allowed = true;
        CHECK(f.up(220).event == Event::None);
    }
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        CHECK(f.move(140).event == Event::None);
        f.policy.cancel(); // foreground changes
        CHECK(f.up(220).event == Event::None);
    }
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        CHECK(f.down(100, 1, 2).event == Event::Suppressed);
        f.event(EV_ABS, ABS_MT_TRACKING_ID, -1, 160);
        f.select(0, 160);
        CHECK(f.move(220).event == Event::None);
        CHECK(f.up(300).event == Event::None);
    }
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        CHECK(f.move(100, 65, 300).event == Event::None);
        CHECK(f.up(140).event == Event::None); // horizontal: no Back
        CHECK(f.down(200).event == Event::Contact);
        CHECK(f.move(230, 80).event == Event::None);
        CHECK(f.up(250).event == Event::None); // tap/graze: no selection
    }
    {
        Fixture f;
        CHECK(f.down(0).event == Event::Contact);
        CHECK(f.move(110).event == Event::None);
        CHECK(f.event(EV_SYN, SYN_DROPPED, 0, 150).event == Event::Desynchronised);
        CHECK(f.move(180).event == Event::None);
        CHECK(f.up(220).event == Event::None);
        CHECK(f.down(400).event == Event::Contact);
        CHECK(f.move(540).event == Event::None);
        CHECK(f.up(620).event == Event::Scroll);
    }
    {
        Fixture f(true); // device opened under a finger
        CHECK(f.down(0).event == Event::None);
        CHECK(f.move(140).event == Event::None);
        CHECK(f.up(220).event == Event::None);
        CHECK(f.down(400).event == Event::Contact);
        CHECK(f.move(540).event == Event::None);
        CHECK(f.up(620).event == Event::Scroll);
    }
    {
        Fixture f;
        CHECK(f.event(EV_ABS, ABS_MT_SLOT, 500, 0).event == Event::Desynchronised);
        CHECK(f.down(10).event == Event::None);
        CHECK(f.up(220).event == Event::None);
    }
    std::cout
        << "PASS: Titan 2 exact identity; no pointer or live movement; disabled/edit/lock, "
           "physical keys, focus, multi-touch, short/horizontal swipe and lost-sync isolation\n";
    return EXIT_SUCCESS;
}
