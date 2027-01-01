#ifndef TRACKPADINPUT_H
#define TRACKPADINPUT_H

#include "touchkeys.h"
#include "titan2touchpolicy.h"
#include "trackpadgesture.h"

#include <QElapsedTimer>
#include <QObject>
#include <QPointF>
#include <QPointer>

class QPointingDevice;
class QSocketNotifier;
class QTimer;
class QWindow;
struct input_event;

// The keyboard's optical trackpad ("BBQX0 trackpad"), read here rather than by
// libinput, whose desktop-mouse acceleration suits it badly.
//   mode "mouse":   it moves the pointer, with a speed curve and sub-pixel
//                   steps; the press is the left button.
//   mode "gesture": a swipe is read whole (TrackpadGesture) as two things
//                   at once: a distance, sent as touchpad scrolling to
//                   what has focus, and deliberate steps, which go to a
//                   focused app's runner (Lifecycle1.Step), which
//                   decides what they move. While a field takes text
//                   swipes move the caret; the press is Enter.
//   navigation:     the shell's own screen in front moves a selection (the
//                   home grid, Frames): steps are step(), the press
//                   activated(), and nothing scrolls.
// On a phone whose keys feel touch (touchKeys), a slide over them is the
// trackpad's movement and TouchKeys tells it from typing.
class TrackpadInput : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString mode READ mode WRITE setMode NOTIFY modeChanged)
    // In gesture mode, content follows the finger; off, it moves the other
    // way, as a BlackBerry's trackpad scrolled.
    Q_PROPERTY(bool naturalScroll MEMBER m_naturalScroll NOTIFY naturalScrollChanged)
    Q_PROPERTY(bool available READ available NOTIFY availableChanged)
    // Moved now or within the last moment: the touchscreen's bottom edge
    // sits just above it, where a thumb on the trackpad grazes the glass.
    Q_PROPERTY(bool active READ active NOTIFY activeChanged)
    // Swipes become strokes ("U", "D", "L", "R") and the press a submit, for
    // the lock screen's combination: nothing reaches a window meanwhile.
    Q_PROPERTY(bool strokes READ strokes WRITE setStrokes NOTIFY strokesChanged)
    // The shell's compositor: whether the focused app takes text.
    Q_PROPERTY(QObject *compositor READ compositor WRITE setCompositor NOTIFY compositorChanged)
    // Set while the shell's own screen in front moves a selection: with no
    // app focused, steps become step() and the press activated(), and
    // nothing scrolls.
    Q_PROPERTY(bool navigation READ navigation WRITE setNavigation NOTIFY navigationChanged)
    // In Android apps the steps are the arrow pad and nothing scrolls
    // (Settings > Trackpad).
    Q_PROPERTY(bool androidArrows MEMBER m_androidArrows NOTIFY androidArrowsChanged)
    // How far a swipe goes, 1 to 5 (Settings > Trackpad); 3 is the tuning as is.
    Q_PROPERTY(int speed READ speed WRITE setSpeed NOTIFY speedChanged)
    // The keys themselves feel touch, and stand in for the trackpad.
    Q_PROPERTY(bool touchKeys READ touchKeys CONSTANT)
    Q_PROPERTY(bool safeShellContext READ safeShellContext WRITE setSafeShellContext NOTIFY
                   safeShellContextChanged)

  public:
    // `touchKeys` is the size in millimetres of the touch surface under the
    // keys, "55.4x27.7" (the device profile's), empty for a trackpad.
    explicit TrackpadInput(const QString &touchKeys = {}, QObject *parent = nullptr,
                           bool titan2 = false);
    ~TrackpadInput() override;

    QString mode() const {
        return m_mode;
    }
    void setMode(const QString &mode);
    bool available() const {
        return m_fd >= 0;
    }
    bool active() const {
        return m_active;
    }
    bool strokes() const {
        return m_strokes;
    }
    void     setStrokes(bool on);
    QObject *compositor() const {
        return m_compositor;
    }
    void setCompositor(QObject *compositor);
    bool navigation() const {
        return m_navigation;
    }
    void setNavigation(bool on);
    int  speed() const {
        return m_speed;
    }
    void setSpeed(int speed);
    bool touchKeys() const {
        return m_keys.width() > 0;
    }
    bool safeShellContext() const {
        return m_safeShellContext;
    }
    void setSafeShellContext(bool safe);
    // What has focus takes text.
    Q_INVOKABLE bool typing() const;

  signals:
    // A key went down (touchKeys only), before what has focus sees it.
    void keyTyped();
    // Quick swipes over the keys while typing: up, from the left, middle or
    // right third of them (0 to 2), and left.
    void suggestionSwiped(int third);
    void wordSwiped();
    void modeChanged();
    void safeShellContextChanged();
    void naturalScrollChanged();
    void availableChanged();
    void activeChanged();
    void strokesChanged();
    void stroke(const QString &direction);
    void strokeSubmit();
    void compositorChanged();
    void navigationChanged();
    void androidArrowsChanged();
    void speedChanged();
    // One step of the selection on the shell's own screen: -1, 0 or 1 on
    // each axis.
    void step(int dx, int dy);
    // One step for the app in front, which decides what it moves.
    void appStep(int dx, int dy);
    void activated();

  private slots:
    void cancelTitan2Touch();

  protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

  private:
    void                     open();
    void                     readEvents();
    void                     used();
    void                     motion(int dx, int dy, qint64 dtMs);
    void                     button(bool pressed);
    void                     moveMouse(int dx, int dy, qint64 dtMs);
    void                     gesture(int dx, int dy);
    int                      focus() const;
    void                     deliverStep(int focus, int dx, int dy);
    void                     stopGestures();
    void                     scroll(const std::vector<TrackpadGesture::Scroll> &scrolls);
    void                     frame();
    void                     applySpeed();
    void                     strokeMotion(int dx, int dy, qint64 dtMs);
    void                     moved();
    void                     report();
    void                     readTouch(const input_event &event);
    void                     readTitan2Touch(const input_event &event);
    qreal                    pixels() const;
    void                     key(int qtKey, int evdevCode);
    QWindow                 *window() const;

    bool                     titan2ScrollAllowed() const;
    const bool               m_titan2;
    bool                     m_safeShellContext = false;
    qint64                   m_lastTouchTrace   = -1000;
    qint64                   m_lastPointerTrace = -1000;
    SableTitan2::TouchPolicy m_titan2Touch;
    int                      m_titan2OpenAttempts = 0;
    int                      m_fd                 = -1;
    QSocketNotifier         *m_notifier           = nullptr;
    QTimer                  *m_idle               = nullptr;
    QTimer                  *m_frame              = nullptr;
    TrackpadGesture          m_gesture; // the distance
    TrackpadGesture          m_stepper; // the steps
    bool                     m_navigation    = false;
    bool                     m_androidArrows = true;
    int                      m_speed         = 3;
    qreal                    m_scale         = 1;
    bool                     m_active        = false;
    bool                     m_naturalScroll = true;
    bool                     m_strokes       = false;
    QPointF                  m_strokeTravel;
    QChar                    m_lastStroke;
    QPointingDevice         *m_device = nullptr;
    QPointer<QObject>        m_compositor;
    QString                  m_mode = QStringLiteral("gesture");
    QPointF                  m_pos;
    QPointF                  m_carry;
    QPointF                  m_steps;
    Qt::MouseButtons         m_buttons;
    QElapsedTimer            m_usedAt;
    QElapsedTimer            m_clock;
    QElapsedTimer            m_lastPhysicalKey;
    qint64                   m_lastFrameMs = 0;
    int                      m_frameDx     = 0;
    int                      m_frameDy     = 0;
    // The touch surface: the contact followed, by its slot, and where it is.
    TouchKeys m_keys;
    int       m_slot        = 0;
    int       m_finger      = -1;
    bool      m_landed      = false;
    bool      m_rejectTouch = false;
    bool      m_lifted      = false;
    int       m_touchX      = 0;
    int       m_touchY      = 0;
    int       m_touchMinX   = 0;
    int       m_touchMinY   = 0;
    qreal     m_mmX         = 0;
    qreal     m_mmY         = 0;
};

#endif
