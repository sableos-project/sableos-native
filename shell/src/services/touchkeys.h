#ifndef TOUCHKEYS_H
#define TOUCHKEYS_H

#include <cstdint>

// What a finger sliding over a keyboard whose keys feel touch means (the
// Unihertz Titan 2; a BlackBerry Passport's did the same). The keys are
// typed on with the same thumbs that swipe, so most of what the surface
// feels is typing, and means nothing:
//   - with no text being typed, a slide is the trackpad's movement;
//   - while typing, only three things count: a quick swipe up (a word of the
//     bar above the keys), a quick swipe left (delete the word before) and,
//     some time after the last key, a slow slide (move the caret).
//
// The distances and times follow what Serlk measured on a Titan 2 for Titan
// DE (github.com/Serlk/titan2-de): its surface is 55.4 x 27.7 mm, and between
// words a thumb drifts over the keys for up to two seconds.
//
// No Qt here: millimetres and milliseconds in, the trackpad's counts out.
class TouchKeys {
  public:
    struct Tuning {
        // A finger must move this far across or along the keys before it is
        // a slide: resting or pressing one moves less.
        double startX = 4.0;
        double startY = 3.0;
        // The same for the caret.
        double caretStartX = 12.0;
        double caretStartY = 6.75;
        // After a key, a touch is the next letter for this long.
        int64_t afterKeyMs      = 180;
        int64_t quickAfterKeyMs = 250;
        int64_t caretAfterKeyMs = 2000;
        // The quick swipes: no longer than this, at least this far, and this
        // many times further than sideways.
        int64_t quickMs   = 350;
        double  upMm      = 8.0;
        double  upRatio   = 3.0;
        double  leftMm    = 15.5;
        double  leftRatio = 2.0;
        // The trackpad's counts in a millimetre: one key across or most of a
        // row along is one step of a selection (22 counts).
        double countsX = 4.0;
        double countsY = 5.5;
    };

    enum class Swipe : std::uint8_t {
        None,
        Up,
        Left
    };
    struct Move {
        int dx = 0;
        int dy = 0;
    };

    explicit TouchKeys(double widthMm = 0, double heightMm = 0)
        : m_width(widthMm)
        , m_height(heightMm) {}

    double width() const {
        return m_width;
    }
    double height() const {
        return m_height;
    }

    // A key went down.
    void key(int64_t ms);
    // A finger landed, `typing` in a text field or not.
    void down(double x, double y, int64_t ms, bool typing);
    // Another joined it: two thumbs typing.
    void another();
    // The first finger moved: the trackpad's movement.
    Move move(double x, double y, int64_t ms);
    // It lifted: the swipe it was.
    Swipe up(int64_t ms);
    void  cancel();

    // Where along the keys the last finger landed: 0 left, 1 middle, 2 right.
    int third() const;

  private:
    Tuning m_tuning;
    double m_width;
    double m_height;

    bool   m_down    = false;
    bool   m_typing  = false;
    bool   m_sliding = false;
    // A key was pressed, or a second finger landed, during this touch.
    bool    m_typed   = false;
    bool    m_hasKey  = false;
    int64_t m_keyMs   = 0;
    int64_t m_downMs  = 0;
    double  m_downX   = 0;
    double  m_downY   = 0;
    double  m_originX = 0;
    double  m_originY = 0;
    double  m_x       = 0;
    double  m_y       = 0;
    double  m_carryX  = 0;
    double  m_carryY  = 0;
};

#endif
