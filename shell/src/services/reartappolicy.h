#pragma once

#include <array>
#include <cmath>
#include <cstddef>
#include <linux/input.h>
#include <optional>

// A rear-panel-only, single-contact protocol-B tap decoder. No Qt device,
// global pointer, gesture synthesis, keyboard events or background thread.
namespace SableRearTap {
    struct Point {
        double x;
        double y;
    };

    class Decoder {
      public:
        static constexpr int MaxSlots = 16;

        Decoder(int slotCount, int initialSlot, int minX, int maxX, int minY, int maxY)
            : m_count(slotCount)
            , m_slot(initialSlot)
            , m_minX(minX)
            , m_maxX(maxX)
            , m_minY(minY)
            , m_maxY(maxY) {
            m_failed = slotCount < 1 || slotCount > MaxSlots || !validSlot(initialSlot) ||
                maxX <= minX || maxY <= minY;
        }

        bool failed() const {
            return m_failed;
        }

        // A tap is delivered once, on release at SYN_REPORT, only if it was
        // a complete single contact inside the calibrated range.
        std::optional<Point> feed(unsigned short type, unsigned short code, int value) {
            if (m_failed)
                return {};
            if (type == EV_SYN) {
                if (code == SYN_DROPPED) {
                    m_failed = true; // require fresh device acquisition
                    return {};
                }
                if (code == SYN_REPORT && m_finished) {
                    m_finished = false;
                    if (!m_rejected && m_contactCount == 0 && m_x && m_y)
                        return Point{*m_x, *m_y};
                }
                return {};
            }
            if (type != EV_ABS)
                return {};
            if (code == ABS_MT_SLOT) {
                if (!validSlot(value))
                    m_failed = true;
                else
                    m_slot = value;
                return {};
            }
            auto &active = m_active[static_cast<std::size_t>(m_slot)];
            if (code == ABS_MT_TRACKING_ID) {
                if (value >= 0) {
                    if (active) {
                        m_failed = true;
                        return {};
                    }
                    if (m_contactCount == 0 && !m_finished) {
                        m_rejected = false;
                        m_primary  = m_slot;
                        m_x.reset();
                        m_y.reset();
                        m_firstX.reset();
                        m_firstY.reset();
                    } else {
                        m_rejected = true;
                    }
                    active = true;
                    ++m_contactCount;
                } else if (active) {
                    active = false;
                    --m_contactCount;
                    if (m_contactCount == 0)
                        m_finished = true;
                }
                return {};
            }
            if (!active || m_slot != m_primary)
                return {};
            if (code == ABS_MT_POSITION_X)
                coordinate(value, m_minX, m_maxX, m_x, m_firstX);
            else if (code == ABS_MT_POSITION_Y)
                coordinate(value, m_minY, m_maxY, m_y, m_firstY);
            return {};
        }

      private:
        bool validSlot(int slot) const {
            return slot >= 0 && slot < m_count && slot < MaxSlots;
        }

        void coordinate(int value, int low, int high, std::optional<double> &current,
                        std::optional<double> &first) {
            if (value < low || value > high) {
                m_rejected = true;
                return;
            }
            const double normalized =
                (static_cast<double>(value) - low) / (static_cast<double>(high) - low);
            if (!first)
                first = normalized;
            if (std::abs(normalized - *first) > 0.06)
                m_rejected = true;
            current = normalized;
        }

        std::array<bool, MaxSlots> m_active{};
        int                        m_count;
        int                        m_slot;
        int                        m_minX;
        int                        m_maxX;
        int                        m_minY;
        int                        m_maxY;
        int                        m_primary      = -1;
        int                        m_contactCount = 0;
        bool                       m_finished     = false;
        bool                       m_rejected     = false;
        bool                       m_failed       = false;
        std::optional<double>      m_x, m_y, m_firstX, m_firstY;
    };
}
