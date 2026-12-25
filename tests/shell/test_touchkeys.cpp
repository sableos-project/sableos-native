#include <QTest>

#include <algorithm>
#include <cmath>

#include "services/touchkeys.h"

// Fingers on a keyboard that feels touch: a slide is movement, typing is
// nothing, and the quick swipes are told from both.
class TestTouchKeys : public QObject {
    Q_OBJECT

    using K = TouchKeys;

    struct Result {
        int      dx = 0, dy = 0;
        K::Swipe swipe = K::Swipe::None;
    };

    // A finger from `x`, `y` over `mmX`, `mmY` in `ms`, a report every 8 ms.
    static Result slide(K &k, bool typing, double x, double y, double mmX, double mmY, int64_t from,
                        int64_t ms) {
        Result r;
        k.down(x, y, from, typing);
        for (int64_t t = 8; t <= ms; t += 8) {
            const double  part = double(t) / double(ms);
            const K::Move m    = k.move(x + mmX * part, y + mmY * part, from + t);
            r.dx += m.dx;
            r.dy += m.dy;
        }
        r.swipe = k.up(from + ms);
        return r;
    }

  private slots:
    void aSlideMovesWhenNotTyping() {
        K            k(55.4, 27.7);
        const Result down = slide(k, false, 20, 4, 0, 15, 0, 200);
        QCOMPARE(down.dx, 0);
        QVERIFY2(down.dy >= 44, qPrintable(QString::number(down.dy))); // two steps and more
        QVERIFY(down.swipe == K::Swipe::None);
        const Result left = slide(k, false, 40, 10, -20, 0, 1000, 200);
        QVERIFY(left.dx <= -44);
        QVERIFY(left.swipe == K::Swipe::None);
    }

    void aRestingFingerIsNothing() {
        K            k(55.4, 27.7);
        const Result r = slide(k, false, 20, 10, 1.5, 1.5, 0, 600);
        QCOMPARE(r.dx, 0);
        QCOMPARE(r.dy, 0);
    }

    void theFingerThatPressedAKeyWaits() {
        K k(55.4, 27.7);
        k.key(990);
        const Result quick = slide(k, false, 20, 4, 0, 10, 1000, 100);
        QCOMPARE(quick.dy, 0);
        const Result slow = slide(k, false, 20, 4, 0, 20, 3000, 200);
        QVERIFY(slow.dy > 0);
    }

    void quickSwipesWhileTyping() {
        K k(55.4, 27.7);
        k.key(0);
        QVERIFY(slide(k, true, 50, 20, 1, -12, 1000, 120).swipe == K::Swipe::Up);
        QCOMPARE(k.third(), 2);
        QVERIFY(slide(k, true, 5, 20, 1, -12, 2000, 120).swipe == K::Swipe::Up);
        QCOMPARE(k.third(), 0);
        const Result left = slide(k, true, 45, 15, -22, 2, 3000, 160);
        QVERIFY(left.swipe == K::Swipe::Left);
        QCOMPARE(left.dx, 0); // the caret stays meanwhile
        QVERIFY(slide(k, true, 45, 15, -8, 0, 4000, 160).swipe == K::Swipe::None);
        QVERIFY(slide(k, true, 10, 15, 22, 2, 5000, 160).swipe == K::Swipe::None);
    }

    void typingIsNoSwipe() {
        K k(55.4, 27.7);
        k.key(1000);
        QVERIFY(slide(k, true, 20, 20, 0, -12, 1100, 120).swipe == K::Swipe::None);
        // A key pressed on the way, or the other thumb landing.
        k.down(45, 15, 5000, true);
        k.move(30, 15, 5050);
        k.key(5060);
        k.move(20, 15, 5100);
        QVERIFY(k.up(5120) == K::Swipe::None);
        k.down(45, 15, 9000, true);
        k.another();
        k.move(20, 15, 9100);
        QVERIFY(k.up(9120) == K::Swipe::None);
    }

    void aSlowSlideMovesTheCaret() {
        K            k(55.4, 27.7);
        const Result r = slide(k, true, 10, 15, 35, 0, 1000, 900);
        QVERIFY(r.dx > 0);
        QCOMPARE(r.dy, 0);
        QVERIFY(r.swipe == K::Swipe::None);
        // Not in the pauses between words, where a thumb drifts over the keys.
        k.key(5000);
        QCOMPARE(slide(k, true, 10, 15, 35, 0, 5400, 900).dx, 0);
    }
};

QTEST_APPLESS_MAIN(TestTouchKeys)
#include "test_touchkeys.moc"
