// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <array>
#include <cmath>
#include <cstdint>
#include <linux/input-event-codes.h>
#include <string_view>

namespace SableTitan2 {
    constexpr std::string_view TouchDevice = "Synaptics s1403";
    constexpr int              MaxSlots    = 32;
    constexpr std::int64_t     QuietMs     = 750;

    constexpr bool             matches(std::string_view name, bool indirectMultitouch) {
        return name == TouchDevice && indirectMultitouch;
    }

    // Positive admission only: an app may temporarily report no text focus
    // during a form transition. Unknown or non-Home contexts are not safe.
    constexpr bool scrollAllowed(bool enabled, bool acquired, bool home, bool unlocked,
                                 bool shellFocusKnown, bool editingKnown, bool editing,
                                 bool strokes) {
        return enabled && acquired && home && unlocked && shellFocusKnown && editingKnown &&
            !editing && !strokes;
    }

    constexpr bool blockPointer(bool owned, bool touchpad, bool wheel, bool allowed) {
        return owned ? !wheel || !allowed : touchpad;
    }

    enum class Event {
        None,
        Contact,
        Suppressed,
        Scroll,
        Desynchronised
    };
    struct Result {
        Event  event      = Event::None;
        double verticalMm = 0;
    };

    // The device emits contacts before mechanical key presses. Do not send
    // any navigation until the entire deliberate, single-finger swipe ends.
    // No motion, inertia, activation, arrows, pointer or password data.
    class TouchPolicy {
      public:
        void configure(int minX, int maxX, int minY, int maxY, double widthMm, double heightMm,
                       bool alreadyTouched, int currentSlot = 0) {
            m_minX        = minX;
            m_minY        = minY;
            m_scaleX      = widthMm / (double(maxX) - minX);
            m_scaleY      = heightMm / (double(maxY) - minY);
            m_slots       = {};
            m_slot        = currentSlot;
            m_touch       = alreadyTouched;
            m_waitForLift = alreadyTouched;
            m_armed       = false;
            m_blocked     = alreadyTouched;
        }

        void cancel() {
            bool contact = m_touch || m_armed;
            for (const auto &slot : m_slots)
                contact = contact || slot.id >= 0;
            m_armed   = false;
            m_blocked = m_blocked || contact;
        }

        void physicalKey(std::int64_t now) {
            m_lastKey = now;
            m_hasKey  = true;
            cancel();
        }

        Result input(unsigned type, unsigned code, int value, std::int64_t now, bool allowed) {
            if (type == EV_SYN && code == SYN_DROPPED) {
                loseSync();
                return {Event::Desynchronised};
            }
            // A freshly opened device can be under a thumb. Likewise, after
            // dropped events, require a real lift before accepting a swipe.
            if (type == EV_KEY && code == BTN_TOUCH) {
                m_touch = value != 0;
                if (m_waitForLift && !m_touch) {
                    m_slots       = {};
                    m_waitForLift = false;
                    // Keep blocked until the following clean neutral frame.
                    m_blocked = true;
                }
                return {};
            }
            if (type == EV_ABS && code == ABS_MT_SLOT) {
                if (value < 0 || value >= MaxSlots) {
                    loseSync();
                    return {Event::Desynchronised};
                }
                m_slot = value;
                return {};
            }
            if (m_waitForLift)
                return {};
            if (type == EV_ABS) {
                Slot &slot = m_slots[static_cast<std::size_t>(m_slot)];
                if (code == ABS_MT_TRACKING_ID) {
                    slot.id     = value;
                    slot.xValid = slot.yValid = false;
                } else if (code == ABS_MT_POSITION_X) {
                    slot.x      = (double(value) - m_minX) * m_scaleX;
                    slot.xValid = true;
                } else if (code == ABS_MT_POSITION_Y) {
                    slot.y      = (double(value) - m_minY) * m_scaleY;
                    slot.yValid = true;
                }
                return {};
            }
            if (type != EV_SYN || code != SYN_REPORT)
                return {};
            return frame(now, allowed);
        }

      private:
        struct Slot {
            int    id     = -1;
            double x      = 0;
            double y      = 0;
            bool   xValid = false;
            bool   yValid = false;
        };

        void loseSync() {
            m_waitForLift = true;
            m_blocked     = true;
            m_armed       = false;
            m_slots       = {};
        }

        Result frame(std::int64_t now, bool allowed) {
            const bool  quiet  = !m_hasKey || now - m_lastKey >= QuietMs;
            int         count  = 0;
            const Slot *single = nullptr;
            for (const auto &slot : m_slots) {
                if (slot.id >= 0) {
                    ++count;
                    single = &slot;
                }
            }
            if (count == 0 && !m_touch) {
                const bool   finish  = m_armed && !m_blocked && allowed && quiet;
                const double dx      = m_lastX - m_startX;
                const double dy      = m_lastY - m_startY;
                const auto   elapsed = now - m_startTime;
                m_armed = m_blocked = false;
                if (finish && elapsed >= 90 && elapsed <= 1500 && std::abs(dy) >= 8.0 &&
                    std::abs(dy) <= 35.0 && std::abs(dy) >= 1.5 * std::abs(dx))
                    return {Event::Scroll, dy};
                return {};
            }
            if (m_blocked)
                return {};
            if (!allowed || !quiet || count > 1) {
                cancel();
                m_blocked = true;
                return {Event::Suppressed};
            }
            // Some drivers report BTN_TOUCH before coordinates. Wait for the
            // first complete single-finger frame; do not invent a position.
            if (count != 1 || !single->xValid || !single->yValid)
                return {};
            if (!m_armed) {
                m_armed    = true;
                m_tracking = single->id;
                m_startX = m_lastX = single->x;
                m_startY = m_lastY = single->y;
                m_startTime        = now;
                return {Event::Contact};
            }
            if (single->id != m_tracking) {
                cancel();
                m_blocked = true;
                return {Event::Suppressed};
            }
            m_lastX = single->x;
            m_lastY = single->y;
            return {};
        }

        std::array<Slot, MaxSlots> m_slots{};
        int                        m_slot        = 0;
        int                        m_tracking    = -1;
        int                        m_minX        = 0;
        int                        m_minY        = 0;
        double                     m_scaleX      = 0;
        double                     m_scaleY      = 0;
        double                     m_startX      = 0;
        double                     m_startY      = 0;
        double                     m_lastX       = 0;
        double                     m_lastY       = 0;
        std::int64_t               m_startTime   = 0;
        std::int64_t               m_lastKey     = 0;
        bool                       m_hasKey      = false;
        bool                       m_touch       = false;
        bool                       m_waitForLift = false;
        bool                       m_armed       = false;
        bool                       m_blocked     = false;
    };
}
