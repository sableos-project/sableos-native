// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <array>
#include <cstdint>

namespace SableKeys {
    // Qt/libinput native scan codes are Linux evdev codes plus eight.
    // Never use the translated Qt::Key to decide whether a printable key
    // is a system action. In particular, remapped letters cannot be Back.
    constexpr unsigned scan(unsigned evdev) {
        return evdev + 8;
    }
    constexpr unsigned LeftAlt  = scan(56);
    constexpr unsigned RightAlt = scan(100);
    constexpr unsigned Fn       = scan(251);

    // The dedicated Fn event is delivered separately by the power-key
    // reader. Only a different real key can turn a tap into a chord.
    constexpr bool fnChordKey(unsigned code) {
        return code >= scan(1) && code < scan(768) && code != Fn;
    }

    enum class Action {
        Pass,
        Consume,
        Back,
        Home,
        Menu,
        Call,
        Hangup,
        Switcher,
        Screenshot,
        Command,
        PageLeft,
        PageRight,
        Quick1,
        Quick2,
        Quick3
    };

    struct Context {
        bool launcher = false;
        bool editing  = false;
        bool fn       = false;
    };

    constexpr bool textKey(unsigned code) {
        return (code >= scan(2) && code <= scan(13)) || (code >= scan(16) && code <= scan(27)) ||
            (code >= scan(30) && code <= scan(41)) || (code >= scan(43) && code <= scan(53)) ||
            code == scan(14) || code == scan(15) || code == scan(28) || code == scan(57) ||
            code == scan(111);
    }

    constexpr Action dedicated(unsigned code) {
        switch (code) {
            case scan(158): return Action::Back;
            case scan(172): return Action::Home;
            case scan(139): return Action::Menu;
            case scan(445): return Action::Call;
            case scan(446): return Action::Hangup;
            case scan(580): return Action::Switcher;
            case scan(99): return Action::Screenshot;
            default: return Action::Pass;
        }
    }

    // Ownership is recorded for each consumed press, so neither autorepeat
    // nor a focus change can turn its release into an unrelated action.
    class Router {
      public:
        Action event(unsigned code, bool press, bool repeat, Context c) {
            if (code >= m_owned.size() || code == 0)
                return Action::Pass;
            if (code == LeftAlt) {
                if (!repeat)
                    m_alt = press;
                return Action::Pass;
            }
            if (!press) {
                const Action owned = m_owned[code];
                if (owned == Action::Pass)
                    return Action::Pass;
                if (repeat)
                    return Action::Consume;
                m_owned[code] = Action::Pass;
                if (owned == Action::Menu && (!c.launcher || c.editing))
                    return Action::Consume;
                return owned;
            }
            if (m_owned[code] != Action::Pass)
                return Action::Consume;
            if (repeat)
                return Action::Pass;
            const bool   home   = c.launcher && !c.editing;
            const Action system = dedicated(code);
            if (system != Action::Pass && (system != Action::Menu || home)) {
                m_owned[code] = system;
                return Action::Consume;
            }
            if (!home || (!m_alt && !c.fn))
                return Action::Pass;
            Action shortcut = Action::Pass;
            if (code == scan(57) && m_alt)
                shortcut = Action::Command;
            else if (code == scan(28) && m_alt)
                shortcut = Action::Menu;
            else if (code == scan(105))
                shortcut = Action::PageLeft;
            else if (code == scan(106))
                shortcut = Action::PageRight;
            else if (code == scan(2) || code == scan(17))
                shortcut = Action::Quick1;
            else if (code == scan(3) || code == scan(18))
                shortcut = Action::Quick2;
            else if (code == scan(4) || code == scan(19))
                shortcut = Action::Quick3;
            if (shortcut != Action::Pass)
                m_owned[code] = Action::Consume;
            return shortcut;
        }

        // Keep release ownership across focus changes; cancel only contextual
        // actions and Alt's home shortcut scope, not actual seat modifiers.
        void contextChanged() {
            m_alt = false;
            for (Action &a : m_owned)
                if (a == Action::Menu)
                    a = Action::Consume;
        }
        bool altHeld() const {
            return m_alt;
        }

      private:
        std::array<Action, 768 + 8> m_owned{};
        bool                        m_alt = false;
    };
} // namespace SableKeys
