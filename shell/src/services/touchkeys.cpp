#include "touchkeys.h"

#include <algorithm>
#include <cmath>

void TouchKeys::key(int64_t ms) {
    m_hasKey  = true;
    m_keyMs   = ms;
    m_typed   = m_down;
    m_sliding = false;
}

void TouchKeys::down(double x, double y, int64_t ms, bool typing) {
    m_down    = true;
    m_typing  = typing;
    m_sliding = false;
    m_typed   = false;
    m_downMs  = ms;
    m_downX = m_originX = m_x = x;
    m_downY = m_originY = m_y = y;
    m_carryX = m_carryY = 0;
}

void TouchKeys::another() {
    m_typed = m_typed || (m_down && m_typing);
}

TouchKeys::Move TouchKeys::move(double x, double y, int64_t ms) {
    if (!m_down)
        return {};
    const double lastX = m_x, lastY = m_y;
    m_x = x;
    m_y = y;
    if (!m_sliding) {
        const int64_t guard = m_typing ? m_tuning.caretAfterKeyMs : m_tuning.afterKeyMs;
        // A finger that types does nothing else until it lifts; one that
        // rests after a key slides from where it is once the time is up.
        if ((m_typing && m_typed) || (m_hasKey && ms - m_keyMs < guard)) {
            m_originX = x;
            m_originY = y;
            return {};
        }
        const double across = (x - m_originX) / (m_typing ? m_tuning.caretStartX : m_tuning.startX);
        const double along  = (y - m_originY) / (m_typing ? m_tuning.caretStartY : m_tuning.startY);
        if (across * across + along * along < 1)
            return {};
        // Still quick enough to be a swipe: known when it lifts.
        if (m_typing && ms - m_downMs <= m_tuning.quickMs)
            return {};
        m_sliding = true;
        return {};
    }
    m_carryX += (x - lastX) * m_tuning.countsX;
    m_carryY += (y - lastY) * m_tuning.countsY;
    const Move out{int(std::trunc(m_carryX)), int(std::trunc(m_carryY))};
    m_carryX -= out.dx;
    m_carryY -= out.dy;
    return out;
}

TouchKeys::Swipe TouchKeys::up(int64_t ms) {
    const bool quick = m_down && m_typing && !m_typed && !m_sliding &&
        ms - m_downMs <= m_tuning.quickMs &&
        (!m_hasKey || m_downMs - m_keyMs >= m_tuning.quickAfterKeyMs);
    cancel();
    if (!quick)
        return Swipe::None;
    const double dx = m_x - m_downX, dy = m_y - m_downY;
    if (-dy >= m_tuning.upMm && -dy >= m_tuning.upRatio * std::abs(dx))
        return Swipe::Up;
    if (-dx >= m_tuning.leftMm && -dx >= m_tuning.leftRatio * std::abs(dy))
        return Swipe::Left;
    return Swipe::None;
}

void TouchKeys::cancel() {
    m_down = m_sliding = m_typed = false;
}

int TouchKeys::third() const {
    return m_width > 0 ? std::clamp(int(m_downX * 3 / m_width), 0, 2) : 0;
}
