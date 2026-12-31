// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <array>
#include <bitset>
#include <string_view>

namespace SableSymbols {
    // TenSeven Keyboard's Titan 2 physical symbol rows, in hardware order.
    // Qt/libinput's native scan codes are evdev codes plus 8.
    inline constexpr std::array<std::string_view, 3> Letters{"QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"};
    inline constexpr std::array<std::string_view, 3> Symbols{"`~!@#$%^&*", "\\|/-_=+[]", "<>(){};"};
    inline constexpr std::array<unsigned, 3>         Starts{24, 38, 52};
    inline constexpr unsigned                        Space     = 65;
    inline constexpr unsigned                        Backspace = 22;
    inline constexpr unsigned                        Return    = 36;
    inline constexpr unsigned                        Escape    = 9;
    inline constexpr unsigned                        Back      = 166;

    inline constexpr char                            symbol(unsigned code) {
        for (unsigned row = 0; row < Starts.size(); ++row)
            if (code >= Starts[row] && code - Starts[row] < Symbols[row].size())
                return Symbols[row][code - Starts[row]];
        return 0;
    }

    enum class Action {
        Pass,
        Consume,
        Commit,
        Emoji,
        Tab,
        Escape
    };
    struct Result {
        Action action = Action::Pass;
        char   text   = 0;
    };

    class State {
      public:
        bool visible() const {
            return m_sheet;
        }
        bool active() const {
            return m_sheet || m_held;
        }
        bool owns(unsigned code) const {
            return code < m_owned.size() && m_owned.test(code);
        }
        bool chordPending() const {
            return m_symCode != 0;
        }

        // Keep ownership until the release, even when focus disappears.
        void cancel() {
            m_sheet = false;
            m_held  = false;
            m_used  = false;
        }

        Result select(unsigned code) {
            if (!m_sheet || !symbol(code))
                return {};
            m_sheet = false;
            return {Action::Commit, symbol(code)};
        }

        Result key(unsigned code, bool sym, bool press, bool repeat, bool enabled) {
            if (!enabled)
                cancel();
            if (code == 0 || code >= m_owned.size())
                return {};
            if (!press) {
                if (!m_owned.test(code))
                    return {};
                if (!repeat) {
                    m_owned.reset(code);
                    const bool wasSym = sym || code == m_symCode;
                    if (wasSym)
                        m_symCode = 0;
                    if (wasSym && m_held) {
                        m_held = false;
                        if (!m_used)
                            m_sheet = !m_sheet;
                    }
                }
                return {Action::Consume};
            }
            if (m_owned.test(code))
                return {Action::Consume};
            if (m_symCode && !m_held) {
                if (!repeat)
                    m_owned.set(code);
                return {Action::Consume};
            }
            if (!enabled || repeat)
                return {};
            if (sym) {
                m_owned.set(code);
                m_held    = true;
                m_symCode = code;
                m_used    = false;
                return {Action::Consume};
            }
            if (!active())
                return {};
            Action     action = Action::Pass;
            const char text   = symbol(code);
            if (text)
                action = Action::Commit;
            else if (code == Space)
                action = m_held ? Action::Tab : Action::Emoji;
            else if (code == Backspace || code == Escape || code == Back || code == Return)
                action = m_held && code == Backspace ? Action::Escape : Action::Consume;
            // An unrelated key must not turn a chord into a tap on release.
            m_used = true;
            if (action == Action::Pass) {
                m_sheet = false;
                return {};
            }
            m_owned.set(code);
            m_sheet = false;
            return {action, text};
        }

      private:
        std::bitset<256> m_owned;
        bool             m_sheet   = false;
        bool             m_held    = false;
        bool             m_used    = false;
        unsigned         m_symCode = 0;
    };
} // namespace SableSymbols
