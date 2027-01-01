#include "../../shell/src/services/reartappolicy.h"

#include <cmath>
#include <cstdlib>
#include <iostream>

using SableRearTap::Decoder;

static void check(bool condition, const char *message) {
    if (!condition) {
        std::cerr << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}

static void down(Decoder &d, int slot = 0) {
    d.feed(EV_ABS, ABS_MT_SLOT, slot);
    d.feed(EV_ABS, ABS_MT_TRACKING_ID, 5);
    d.feed(EV_ABS, ABS_MT_POSITION_X, 100);
    d.feed(EV_ABS, ABS_MT_POSITION_Y, 200);
    check(!d.feed(EV_SYN, SYN_REPORT, 0), "press fired before release");
}

static auto up(Decoder &d, int slot = 0) {
    d.feed(EV_ABS, ABS_MT_SLOT, slot);
    d.feed(EV_ABS, ABS_MT_TRACKING_ID, -1);
    return d.feed(EV_SYN, SYN_REPORT, 0);
}

int main() {
    Decoder valid(4, 0, 0, 409, 0, 501);
    down(valid);
    const auto tap = up(valid);
    check(tap.has_value() && std::abs(tap->x - 100.0 / 409) < 0.0001 &&
              std::abs(tap->y - 200.0 / 501) < 0.0001,
          "complete release did not map into rear-panel coordinates");
    check(!valid.feed(EV_SYN, SYN_REPORT, 0), "duplicate release");
    down(valid, 1);
    check(up(valid, 1).has_value(), "second isolated contact not accepted");

    Decoder moving(4, 0, 0, 409, 0, 501);
    down(moving);
    moving.feed(EV_ABS, ABS_MT_POSITION_X, 300);
    moving.feed(EV_ABS, ABS_MT_POSITION_X, 100);
    check(!up(moving), "swipe must not become a tap");

    Decoder multiple(4, 0, 0, 409, 0, 501);
    down(multiple);
    down(multiple, 1);
    check(!up(multiple, 0) && !up(multiple, 1), "multitouch must not trigger an action");
    down(multiple);
    check(up(multiple).has_value(), "fresh single contact after multitouch");

    Decoder missing(4, 0, 0, 409, 0, 501);
    missing.feed(EV_ABS, ABS_MT_TRACKING_ID, 1);
    missing.feed(EV_ABS, ABS_MT_POSITION_X, 20);
    check(!up(missing), "missing axis must fail closed");
    down(missing);
    missing.feed(EV_ABS, ABS_MT_POSITION_Y, 502);
    check(!up(missing), "out of bounds must fail closed");

    Decoder lost(4, 0, 0, 409, 0, 501);
    down(lost);
    lost.feed(EV_SYN, SYN_DROPPED, 0);
    check(lost.failed() && !up(lost), "lost sync must latch until reacquisition");
    Decoder badSlot(4, 0, 0, 409, 0, 501);
    badSlot.feed(EV_ABS, ABS_MT_SLOT, 99);
    check(badSlot.failed(), "out of bounds slot not rejected");
    Decoder badRange(4, 0, 0, 0, 0, 501);
    check(badRange.failed(), "invalid range not rejected");
    Decoder keys(4, 0, 0, 409, 0, 501);
    keys.feed(EV_KEY, KEY_E, 1);
    keys.feed(EV_KEY, KEY_E, 0);
    check(!keys.feed(EV_SYN, SYN_REPORT, 0), "ordinary key must not trigger rear action");
    std::cout << "PASS: rear-panel tap, release, movement, multitouch, sync loss and bounds\n";
}
