#include "trackpadinput.h"
#include "../../../sable/input/inputtrace.h"

#include <QDir>
#include <QGuiApplication>
#include <QInputMethodQueryEvent>
#include <QKeyEvent>
#include <QPointingDevice>
#include <QScreen>
#include <QSocketNotifier>
#include <QTimer>
#include <QWindow>
#include <qpa/qwindowsysteminterface.h>

#include <cmath>
#include <fcntl.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <unistd.h>

namespace {
    // Mouse: px per count, from precise when slow to quick when fast. Speed
    // is in counts per 8 ms, about one report of the 129 Hz sensor.
    constexpr qreal kSlowGain  = 0.7;
    constexpr qreal kGainSlope = 0.35;
    constexpr qreal kMaxSpeed  = 10.0;
    // WaylandCompositor::TrackpadFocus.
    constexpr int kFocusShell   = 0;
    constexpr int kFocusAndroid = 1;
    // Gesture: counts per caret step (scrolling is TrackpadGesture's).
    constexpr qreal kCaretStep = 10.0;
    // A flick moves on with the display.
    constexpr int kFrameMs = 16;
    // How long after its last report the trackpad still counts as in use.
    constexpr int kActiveMs = 500;
    // How often a moving finger counts as use of the phone.
    constexpr qint64 kUsedEveryMs = 250;
    // Counts along one axis that make a stroke, and the pause that ends one:
    // a long swipe is one stroke; the same direction again needs a pause.
    constexpr qreal  kStrokeCounts  = 40.0;
    constexpr qint64 kStrokePauseMs = 200;

    bool             isTrackpad(int fd) {
        char name[128] = {};
        if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) < 0)
            return false;
        unsigned long rel = 0;
        if (ioctl(fd, EVIOCGBIT(EV_REL, sizeof(rel)), &rel) < 0)
            return false;
        return QByteArray(name).contains("trackpad") && (rel & (1UL << REL_X));
    }

    // The surface under the keys: feels touch, and is no screen.
    bool isTouchSurface(int fd) {
        unsigned long props = 0;
        unsigned long abs   = 0;
        return ioctl(fd, EVIOCGPROP(sizeof(props)), &props) >= 0 &&
            (props & (1UL << INPUT_PROP_POINTER)) && !(props & (1UL << INPUT_PROP_DIRECT)) &&
            ioctl(fd, EVIOCGBIT(EV_ABS, sizeof(abs)), &abs) >= 0 &&
            (abs & (1UL << ABS_MT_POSITION_X)) && (abs & (1UL << ABS_MT_SLOT));
    }

    TouchKeys touchKeysOf(const QString &size) {
        const qreal width  = size.section(u'x', 0, 0).toDouble();
        const qreal height = size.section(u'x', 1, 1).toDouble();
        return width > 0 && height > 0 ? TouchKeys(width, height) : TouchKeys();
    }
} // namespace

TrackpadInput::TrackpadInput(const QString &touchKeys, QObject *parent, bool titan2)
    : QObject(parent)
    , m_titan2(titan2)
    , m_keys(touchKeysOf(touchKeys)) {
    if (m_titan2) {
        m_mode = QStringLiteral("titan2-off");
        qWarning().noquote() << "[SableTitan2Input] R2.6B selected=titan2 effective-mode=off";
    }
    m_clock.start();
    // Typing and swiping are told apart by when the keys are pressed.
    if (m_titan2 || this->touchKeys())
        QCoreApplication::instance()->installEventFilter(this);
    if (m_titan2)
        connect(qGuiApp, &QGuiApplication::focusObjectChanged, this,
                [this](QObject *) { m_titan2Touch.cancel(); });
    m_device = new QPointingDevice(
        m_titan2 ? QStringLiteral("Sable Titan 2 scroll") : QStringLiteral("BBQX0 trackpad"),
        0x7470, QInputDevice::DeviceType::Mouse, QPointingDevice::PointerType::Generic,
        QInputDevice::Capability::Position | QInputDevice::Capability::Scroll, 1, 1, QString(),
        QPointingDeviceUniqueId(), this);
    QWindowSystemInterface::registerInputDevice(m_device);
    m_idle = new QTimer(this);
    m_idle->setSingleShot(true);
    m_idle->setInterval(kActiveMs);
    connect(m_idle, &QTimer::timeout, this, [this] {
        m_active = false;
        emit activeChanged();
    });
    m_frame = new QTimer(this);
    m_frame->setInterval(kFrameMs);
    m_frame->setTimerType(Qt::PreciseTimer);
    connect(m_frame, &QTimer::timeout, this, &TrackpadInput::frame);
    applySpeed();
    open();
}

// Settings > Trackpad's speed scales how far a swipe goes, how soon a
// selection or the caret steps and how far the pointer moves, around the
// built-in tuning.
void TrackpadInput::applySpeed() {
    static const double kSpeedScale[] = {0.6, 0.8, 1.0, 1.25, 1.55};
    const double        scale         = kSpeedScale[qBound(1, m_speed, 5) - 1];
    m_scale                           = scale;
    TrackpadGesture::Tuning tuning;
    // The tuning's pixels are the Q25's.
    const double px = pixels();
    tuning.slowGain *= scale * px;
    tuning.gainSlope *= scale * px;
    tuning.flingMinVelocity *= px;
    tuning.flingMinTravel *= px;
    tuning.maxFling *= px;
    tuning.stepCounts /= scale;
    tuning.fastStepCounts /= scale;
    m_gesture.tuning() = tuning;
    m_stepper.tuning() = tuning;
}

void TrackpadInput::setSpeed(int speed) {
    speed = qBound(1, speed, 5);
    if (m_speed == speed)
        return;
    m_speed = speed;
    applySpeed();
    emit speedChanged();
}

void TrackpadInput::setNavigation(bool on) {
    if (m_navigation == on)
        return;
    m_navigation = on;
    stopGestures();
    emit navigationChanged();
}

// The touch keys' phone has twice the Q25's pixels on much the same glass.
qreal TrackpadInput::pixels() const {
    const QScreen *screen = QGuiApplication::primaryScreen();
    if (!touchKeys() || !screen)
        return 1;
    return qMax(1.0, qMin(screen->size().width(), screen->size().height()) / 720.0);
}

// A swipe under way ends where it is: its scroll stops, its steps reset.
void TrackpadInput::stopGestures() {
    scroll(m_gesture.stop());
    m_stepper.stop();
    m_frame->stop();
}

TrackpadInput::~TrackpadInput() {
    if (m_fd >= 0) {
        ioctl(m_fd, EVIOCGRAB, 0);
        ::close(m_fd);
    }
}

void TrackpadInput::setMode(const QString &wanted) {
    // Touch keys have no press to click a pointer with.
    const QString mode = m_titan2 ?
        (wanted == QLatin1String("titan2-scroll") ? wanted : QStringLiteral("titan2-off")) :
        (touchKeys() ? QStringLiteral("gesture") : wanted);
    if (m_mode == mode)
        return;
    m_mode = mode;
    if (m_titan2) {
        m_titan2Touch.cancel();
        qWarning().noquote() << (m_mode == QLatin1String("titan2-scroll") ?
                                     "[SableTitan2Input] effective-mode=home-scroll" :
                                     "[SableTitan2Input] effective-mode=off");
    }
    m_carry = m_steps = QPointF();
    stopGestures();
    emit modeChanged();
}

void TrackpadInput::setCompositor(QObject *compositor) {
    if (m_compositor == compositor)
        return;
    if (m_titan2 && m_compositor)
        disconnect(m_compositor, SIGNAL(nativeTextInputPanelRequested(bool)), this,
                   SLOT(cancelTitan2Touch()));
    m_compositor = compositor;
    if (m_titan2) {
        m_titan2Touch.cancel();
        if (m_compositor)
            connect(m_compositor, SIGNAL(nativeTextInputPanelRequested(bool)), this,
                    SLOT(cancelTitan2Touch()));
    }
    emit compositorChanged();
}

// The keyboard's driver can load after the shell: look again for a minute.
void TrackpadInput::open() {
    const QStringList nodes =
        QDir(QStringLiteral("/dev/input")).entryList({QStringLiteral("event*")}, QDir::System);
    for (const QString &node : nodes) {
        const QByteArray path = QByteArrayLiteral("/dev/input/") + node.toLocal8Bit();
        const int        fd   = ::open(path.constData(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
        if (fd < 0)
            continue;
        if (m_titan2) {
            char          name[128] = {};
            input_absinfo x{}, y{}, slot{};
            if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) < 0 ||
                std::string_view(name) != SableTitan2::TouchDevice) {
                ::close(fd);
                continue;
            }
            if (!SableTitan2::matches(name, isTouchSurface(fd)) ||
                ioctl(fd, EVIOCGABS(ABS_MT_POSITION_X), &x) < 0 ||
                ioctl(fd, EVIOCGABS(ABS_MT_POSITION_Y), &y) < 0 ||
                ioctl(fd, EVIOCGABS(ABS_MT_SLOT), &slot) < 0 || x.maximum <= x.minimum ||
                y.maximum <= y.minimum || slot.minimum != 0 ||
                slot.maximum >= SableTitan2::MaxSlots || slot.value < 0 ||
                slot.value > slot.maximum || !touchKeys()) {
                if (m_titan2OpenAttempts == 0)
                    qWarning().noquote() << "[SableTitan2Input] capacitive-capability-check-failed";
                ::close(fd);
                continue;
            }
            if (ioctl(fd, EVIOCGRAB, 1) < 0) {
                if (m_titan2OpenAttempts == 0)
                    qWarning().noquote() << "[SableTitan2Input] capacitive-grab-failed";
                ::close(fd);
                continue;
            }
            unsigned char keys[(KEY_MAX + 8) / 8] = {};
            const bool    touched                 = ioctl(fd, EVIOCGKEY(sizeof(keys)), keys) < 0 ||
                (keys[BTN_TOUCH / 8] & (1u << (BTN_TOUCH % 8)));
            m_titan2Touch.configure(x.minimum, x.maximum, y.minimum, y.maximum, m_keys.width(),
                                    m_keys.height(), touched, slot.value);
            m_fd                 = fd;
            m_titan2OpenAttempts = 0;
            m_notifier           = new QSocketNotifier(fd, QSocketNotifier::Read, this);
            connect(m_notifier, &QSocketNotifier::activated, this, &TrackpadInput::readEvents);
            qWarning().noquote() << "[SableTitan2Input] capacitive-device-acquired exclusive=true";
            SableInputTrace::state("touchkeys", "raw-device-grabbed=", true);
            emit availableChanged();
            return;
        }
        // Grabbed, so libinput no longer moves Qt's pointer with it.
        if ((touchKeys() ? isTouchSurface(fd) : isTrackpad(fd)) && ioctl(fd, EVIOCGRAB, 1) == 0) {
            if (touchKeys()) {
                input_absinfo x{}, y{}, slot{};
                ioctl(fd, EVIOCGABS(ABS_MT_POSITION_X), &x);
                ioctl(fd, EVIOCGABS(ABS_MT_POSITION_Y), &y);
                ioctl(fd, EVIOCGABS(ABS_MT_SLOT), &slot);
                m_touchMinX = x.minimum;
                m_touchMinY = y.minimum;
                m_mmX       = m_keys.width() / qMax(1, x.maximum - x.minimum);
                m_mmY       = m_keys.height() / qMax(1, y.maximum - y.minimum);
                m_slot      = slot.value;
                m_finger    = -1;
            }
            m_fd       = fd;
            m_notifier = new QSocketNotifier(fd, QSocketNotifier::Read, this);
            connect(m_notifier, &QSocketNotifier::activated, this, &TrackpadInput::readEvents);
            SableInputTrace::state("touchkeys", "raw-device-grabbed=", true);
            emit availableChanged();
            return;
        }
        ::close(fd);
    }
    if (m_titan2) {
        if (++m_titan2OpenAttempts < 30)
            QTimer::singleShot(2000, this, &TrackpadInput::open);
        else
            qWarning().noquote()
                << "[SableTitan2Input] capacitive-device-unavailable; scrolling disabled";
        return;
    }
    static int tries = 0;
    if (++tries < 30)
        QTimer::singleShot(2000, this, &TrackpadInput::open);
}

void TrackpadInput::readEvents() {
    input_event   events[64];
    const ssize_t n = ::read(m_fd, events, sizeof(events));
    if (n < 0 || (n == 0 && m_titan2)) {
        if (n < 0 && (errno == EAGAIN || (m_titan2 && errno == EINTR)))
            return;
        if (m_titan2) {
            m_titan2Touch.cancel();
            qWarning().noquote() << "[SableTitan2Input] capacitive-device-disconnected";
        }
        delete m_notifier;
        m_notifier = nullptr;
        ::close(m_fd);
        m_fd = -1;
        emit availableChanged();
        QTimer::singleShot(2000, this, &TrackpadInput::open);
        return;
    }
    for (ssize_t i = 0; i < n / ssize_t(sizeof(input_event)); ++i) {
        const input_event &e = events[i];
        if (m_titan2) {
            readTitan2Touch(e);
            continue;
        }
        if (touchKeys()) {
            readTouch(e);
            continue;
        }
        // Movement, not the press: a press with nothing selected only shows
        // the selection.
        if (e.type == EV_REL)
            moved();
        if (e.type == EV_REL && e.code == REL_X) {
            m_frameDx += e.value;
        } else if (e.type == EV_REL && e.code == REL_Y) {
            m_frameDy += e.value;
        } else if (e.type == EV_KEY && e.code == BTN_LEFT && e.value != 2) {
            button(e.value == 1);
        } else if (e.type == EV_SYN && e.code == SYN_REPORT) {
            report();
        }
    }
}

void TrackpadInput::moved() {
    m_idle->start();
    if (!m_active) {
        m_active = true;
        emit activeChanged();
    }
}

void TrackpadInput::report() {
    if (!m_frameDx && !m_frameDy)
        return;
    const qint64 now = m_clock.elapsed();
    motion(m_frameDx, m_frameDy, now - m_lastFrameMs);
    m_lastFrameMs = now;
    m_frameDx = m_frameDy = 0;
}

// Titan 2's sensor is separate from the keyboard matrix. Never forward its
// events as mouse motion or key events. Only a completed vertical swipe is
// emitted, under an explicit opt-in, with no kinetic scroll or lock gesture.
void TrackpadInput::cancelTitan2Touch() {
    m_titan2Touch.cancel();
}

void TrackpadInput::setSafeShellContext(bool safe) {
    if (m_safeShellContext == safe)
        return;
    m_safeShellContext = safe;
    if (m_titan2) {
        m_titan2Touch.cancel();
        SableInputTrace::state("titan2-touch", "home-context=", safe);
    }
    emit safeShellContextChanged();
}

bool TrackpadInput::titan2ScrollAllowed() const {
    if (!m_titan2 || !m_compositor || !m_safeShellContext || m_fd < 0 ||
        m_mode != QLatin1String("titan2-scroll") || m_strokes)
        return false;
    int        focused    = -1;
    bool       editing    = true;
    const bool focusKnown = QMetaObject::invokeMethod(
        m_compositor, "trackpadFocus", Qt::DirectConnection, Q_RETURN_ARG(int, focused));
    const bool editingKnown = QMetaObject::invokeMethod(
        m_compositor, "sableEditing", Qt::DirectConnection, Q_RETURN_ARG(bool, editing));
    return SableTitan2::scrollAllowed(
        true, true, m_compositor->property("sableLauncherActive").toBool(),
        m_compositor->property("sableInputUnlocked").toBool(), focusKnown && focused == kFocusShell,
        editingKnown, editing, m_strokes);
}

void TrackpadInput::readTitan2Touch(const input_event &event) {
    const bool report  = event.type == EV_SYN && event.code == SYN_REPORT;
    const bool allowed = report && titan2ScrollAllowed();
    if (report && m_clock.elapsed() - m_lastTouchTrace >= 500 && SableInputTrace::enabled()) {
        m_lastTouchTrace = m_clock.elapsed();
        SableInputTrace::state("titan2-touch", "raw-frame-allowed=", allowed);
    }
    const auto result =
        m_titan2Touch.input(event.type, event.code, event.value, m_clock.elapsed(), allowed);
    using SableTitan2::Event;
    switch (result.event) {
        case Event::Contact: SableInputTrace::state("titan2-touch", "contact-armed=", true); break;
        case Event::Suppressed:
            SableInputTrace::state("titan2-touch", "contact-suppressed=", true);
            break;
        case Event::Desynchronised:
            SableInputTrace::state("titan2-touch", "desynchronised=", true);
            break;
        case Event::Scroll: {
            if (!titan2ScrollAllowed())
                return;
            const double distance = result.verticalMm * 12.0 * m_scale * pixels();
            SableInputTrace::state("titan2-touch", "scroll-completed=", true);
            used();
            scroll({{0, 0, TrackpadGesture::Phase::Begin},
                    {0, distance, TrackpadGesture::Phase::Update},
                    {0, 0, TrackpadGesture::Phase::End}});
            break;
        }
        case Event::None: break;
    }
}

// The first finger down is followed until it lifts; the kernel's slots keep
// it apart from the next thumb on its way to a key.
void TrackpadInput::readTouch(const input_event &e) {
    if (e.type == EV_ABS) {
        if (e.code == ABS_MT_SLOT) {
            m_slot = e.value;
        } else if (e.code == ABS_MT_TRACKING_ID && e.value >= 0) {
            if (m_finger < 0) {
                m_finger = m_slot;
                m_landed = true;
            } else if (m_slot != m_finger) {
                m_keys.another();
            }
        } else if (e.code == ABS_MT_TRACKING_ID && m_slot == m_finger) {
            m_lifted = true;
        } else if (e.code == ABS_MT_POSITION_X && m_slot == m_finger) {
            m_touchX = e.value;
        } else if (e.code == ABS_MT_POSITION_Y && m_slot == m_finger) {
            m_touchY = e.value;
        }
        return;
    }
    if (e.type != EV_SYN)
        return;
    if (e.code == SYN_DROPPED) {
        m_keys.cancel();
        m_finger = -1;
        m_landed = m_lifted = false;
        m_rejectTouch       = false;
        return;
    }
    if (e.code != SYN_REPORT || m_finger < 0)
        return;
    const qint64 now = m_clock.elapsed();
    const qreal  x   = (m_touchX - m_touchMinX) * m_mmX;
    const qreal  y   = (m_touchY - m_touchMinY) * m_mmY;
    if (m_landed) {
        m_rejectTouch = touchKeys() &&
            (typing() || (m_lastPhysicalKey.isValid() && m_lastPhysicalKey.elapsed() < 500));
        SableInputTrace::state("touchkeys", "contact-suppressed=", m_rejectTouch);
        m_keys.down(x, y, now, typing() || m_rejectTouch);
    } else {
        if (touchKeys() && typing() && !m_rejectTouch) {
            m_rejectTouch = true;
            stopGestures();
            SableInputTrace::state("touchkeys", "contact-suppressed=", true);
        }
        const TouchKeys::Move move = m_rejectTouch ? TouchKeys::Move{} : m_keys.move(x, y, now);
        m_frameDx += move.dx;
        m_frameDy += move.dy;
        if (move.dx || move.dy)
            moved();
        report();
    }
    m_landed = false;
    if (!m_lifted)
        return;
    m_lifted         = false;
    m_finger         = -1;
    const auto swipe = m_keys.up(now);
    if (touchKeys()) {
        m_rejectTouch = false;
        return; // Titan 2: no implicit word selection or deletion.
    }
    switch (swipe) {
        case TouchKeys::Swipe::Up:
            used();
            emit suggestionSwiped(m_keys.third());
            break;
        case TouchKeys::Swipe::Left:
            used();
            emit wordSwiped();
            break;
        case TouchKeys::Swipe::None: break;
    }
}

// Every key comes to the window first. The arrows are the caret's, sent from
// here as a finger slides.
bool TrackpadInput::eventFilter(QObject *watched, QEvent *event) {
    // Secondary Qt input paths are never allowed to turn the capacitive
    // keypad into a pointer. The owned synthetic device may only scroll
    // in an affirmatively safe context, including at queued delivery.
    if (m_titan2 && event->isPointerEvent()) {
        const auto *pointer  = static_cast<QPointerEvent *>(event);
        const auto *device   = pointer->pointingDevice();
        const bool  owned    = device && device == m_device;
        const bool  touchpad = device &&
            (device->name() == QLatin1String("Synaptics s1403") ||
             device->type() == QInputDevice::DeviceType::TouchPad);
        const bool wheel   = event->type() == QEvent::Wheel;
        const bool blocked = SableTitan2::blockPointer(owned, touchpad, wheel,
                                                       owned && wheel && titan2ScrollAllowed());
        if (blocked || event->type() == QEvent::Wheel ||
            event->type() == QEvent::MouseButtonPress) {
            if (m_clock.elapsed() - m_lastPointerTrace >= 250 && SableInputTrace::enabled()) {
                m_lastPointerTrace = m_clock.elapsed();
                SableInputTrace::state("titan2-pointer", "owned=", owned);
                SableInputTrace::state("titan2-pointer", "touchpad-class=", touchpad);
                SableInputTrace::state("titan2-pointer", "blocked=", blocked);
            }
        }
        if (blocked)
            return true;
    }
    if (event->type() == QEvent::KeyPress && event->spontaneous() && watched->isWindowType()) {
        if (m_titan2)
            m_titan2Touch.physicalKey(m_clock.elapsed());
        const int key = static_cast<QKeyEvent *>(event)->key();
        if (key < Qt::Key_Left || key > Qt::Key_Down) {
            m_keys.key(m_clock.elapsed());
            m_lastPhysicalKey.start();
            if (touchKeys()) {
                m_rejectTouch = true;
                stopGestures();
            }
            emit keyTyped();
        }
    }
    return QObject::eventFilter(watched, event);
}

void TrackpadInput::setStrokes(bool on) {
    if (m_strokes == on)
        return;
    if (m_titan2)
        m_titan2Touch.cancel();
    m_strokes      = on;
    m_strokeTravel = QPointF();
    m_lastStroke   = QChar();
    emit strokesChanged();
}

void TrackpadInput::strokeMotion(int dx, int dy, qint64 dtMs) {
    if (dtMs > kStrokePauseMs) {
        m_strokeTravel = QPointF();
        m_lastStroke   = QChar();
    }
    m_strokeTravel += QPointF(dx, dy);
    const qreal x = m_strokeTravel.x(), y = m_strokeTravel.y();
    if (qMax(std::abs(x), std::abs(y)) < kStrokeCounts)
        return;
    const QChar direction =
        std::abs(x) >= std::abs(y) ? QChar(x > 0 ? 'R' : 'L') : QChar(y > 0 ? 'D' : 'U');
    m_strokeTravel = QPointF();
    if (direction == m_lastStroke)
        return;
    m_lastStroke = direction;
    emit stroke(QString(direction));
}

// Steps and scrolls reach what has focus without passing the window as input,
// where the compositor sees that the phone is in use: the screen went off on
// someone who only used the trackpad.
void TrackpadInput::used() {
    if (!m_compositor || (m_usedAt.isValid() && m_usedAt.elapsed() < kUsedEveryMs))
        return;
    m_usedAt.start();
    QMetaObject::invokeMethod(m_compositor, "userActivity", Qt::DirectConnection);
}

void TrackpadInput::motion(int dx, int dy, qint64 dtMs) {
    used();
    if (m_strokes)
        strokeMotion(dx, dy, dtMs);
    else if (touchKeys())
        gesture(dx, dy);
    else if (m_mode == QLatin1String("mouse"))
        moveMouse(dx, dy, dtMs);
    else
        gesture(dx, dy);
}

QWindow *TrackpadInput::window() const {
    if (QWindow *focus = QGuiApplication::focusWindow())
        return focus;
    const auto windows = QGuiApplication::topLevelWindows();
    return windows.isEmpty() ? nullptr : windows.first();
}

void TrackpadInput::moveMouse(int dx, int dy, qint64 dtMs) {
    if (m_titan2)
        return;
    QWindow *w = window();
    if (!w)
        return;
    if (m_pos.isNull())
        m_pos = QPointF(w->width() / 2.0, w->height() / 2.0);
    // A pause starts a new movement at the slow, precise gain.
    const qreal ms    = dtMs > 100 ? 8.0 : qMax<qreal>(dtMs, 4.0);
    const qreal speed = std::hypot(dx, dy) * 8.0 / ms;
    const qreal gain  = kSlowGain + kGainSlope * qBound<qreal>(0.0, speed - 1.0, kMaxSpeed);
    m_carry += QPointF(dx, dy) * gain * m_scale * pixels();
    const QPointF step(std::trunc(m_carry.x()), std::trunc(m_carry.y()));
    m_carry -= step;
    if (step.isNull())
        return;
    m_pos.setX(qBound<qreal>(0, m_pos.x() + step.x(), w->width() - 1));
    m_pos.setY(qBound<qreal>(0, m_pos.y() + step.y(), w->height() - 1));
    QWindowSystemInterface::handleMouseEvent(w, ulong(m_clock.elapsed()), m_device, m_pos,
                                             w->mapToGlobal(m_pos), m_buttons, Qt::NoButton,
                                             QEvent::MouseMove);
}

bool TrackpadInput::typing() const {
    // A Wayland client can still have an active text-input surface while
    // the compositor has no local Qt focus object.
    bool enabled = false;
    if (m_compositor)
        QMetaObject::invokeMethod(m_compositor, "focusedTextInputEnabled", Qt::DirectConnection,
                                  Q_RETURN_ARG(bool, enabled));
    if (enabled)
        return true;
    QObject *focus = QGuiApplication::focusObject();
    if (!focus)
        return false;
    QInputMethodQueryEvent query(Qt::ImEnabled);
    QCoreApplication::sendEvent(focus, &query);
    return query.value(Qt::ImEnabled).toBool();
}

// What has focus, as the compositor sees it (TrackpadFocus).
int TrackpadInput::focus() const {
    int focus = 0; // the shell's own screen
    if (m_compositor)
        QMetaObject::invokeMethod(m_compositor, "trackpadFocus", Qt::DirectConnection,
                                  Q_RETURN_ARG(int, focus));
    return focus;
}

// A step goes to what is in front, which decides what it moves: the
// shell's own screen, an Android window as its arrow pad, else the app in
// front (appStep, through Tasks to its runner).
void TrackpadInput::deliverStep(int focus, int dx, int dy) {
    if (m_titan2)
        return;
    if (focus == kFocusShell && m_navigation) {
        emit step(dx, dy);
    } else if (focus == kFocusAndroid && m_androidArrows) {
        if (dy)
            key(dy > 0 ? Qt::Key_Down : Qt::Key_Up, dy > 0 ? KEY_DOWN : KEY_UP);
        else
            key(dx > 0 ? Qt::Key_Right : Qt::Key_Left, dx > 0 ? KEY_RIGHT : KEY_LEFT);
    } else {
        emit appStep(dx, dy);
    }
}

void TrackpadInput::gesture(int dx, int dy) {
    if (m_titan2)
        return;
    QWindow *w = window();
    if (!w)
        return;
    const qint64 now = m_clock.elapsed();
    if (touchKeys()) {
        if (m_rejectTouch || typing() ||
            (m_lastPhysicalKey.isValid() && m_lastPhysicalKey.elapsed() < 500)) {
            stopGestures();
            return;
        }
        scroll(m_gesture.scroll(dx, dy, now));
        if (!m_frame->isActive())
            m_frame->start();
        return;
    }
    if (typing()) {
        stopGestures();
        const qreal caretStep = kCaretStep / m_scale;
        m_steps += QPointF(dx, dy);
        while (qMax(std::abs(m_steps.x()), std::abs(m_steps.y())) >= caretStep) {
            if (std::abs(m_steps.x()) >= std::abs(m_steps.y())) {
                const bool right = m_steps.x() > 0;
                key(right ? Qt::Key_Right : Qt::Key_Left, right ? KEY_RIGHT : KEY_LEFT);
                m_steps.rx() -= right ? caretStep : -caretStep;
            } else {
                const bool down = m_steps.y() > 0;
                key(down ? Qt::Key_Down : Qt::Key_Up, down ? KEY_DOWN : KEY_UP);
                m_steps.ry() -= down ? caretStep : -caretStep;
            }
        }
        return;
    }
    m_steps = QPointF();
    // The same reports read twice: as steps, and as the distance, which
    // scrolls unless the steps alone move what has focus.
    const int focus = this->focus();
    for (const TrackpadGesture::Step &s : m_stepper.navigate(dx, dy, now))
        deliverStep(focus, s.dx, s.dy);
    const bool stepsOnly =
        (focus == kFocusShell && m_navigation) || (focus == kFocusAndroid && m_androidArrows);
    if (!stepsOnly)
        scroll(m_gesture.scroll(dx, dy, now));
    if (!m_frame->isActive())
        m_frame->start();
}

// Between reports: a swipe's end, a flick's next move.
void TrackpadInput::frame() {
    if (touchKeys() &&
        (typing() || (m_lastPhysicalKey.isValid() && m_lastPhysicalKey.elapsed() < 500))) {
        stopGestures();
        return;
    }
    const qint64 now = m_clock.elapsed();
    scroll(m_gesture.tick(now));
    m_stepper.tick(now);
    if (!m_gesture.busy() && !m_stepper.busy())
        m_frame->stop();
}

// As a touchpad scrolls, in phases, so a list follows the swipe exactly and
// settles where it ends; the flick's moves are more of the same swipe.
void TrackpadInput::scroll(const std::vector<TrackpadGesture::Scroll> &scrolls) {
    if (m_titan2 && !titan2ScrollAllowed())
        return;
    QWindow *w = window();
    if (!w)
        return;
    const QPointF centre(w->width() / 2.0, w->height() / 2.0);
    const qreal   sign = m_naturalScroll ? 1 : -1;
    for (const TrackpadGesture::Scroll &s : scrolls) {
        const QPoint    pixels(qRound(s.dx * sign), qRound(s.dy * sign));
        Qt::ScrollPhase phase = Qt::ScrollUpdate;
        if (s.phase == TrackpadGesture::Phase::Begin)
            phase = Qt::ScrollBegin;
        else if (s.phase == TrackpadGesture::Phase::End)
            phase = Qt::ScrollEnd;
        QWindowSystemInterface::handleWheelEvent(
            w, ulong(m_clock.elapsed()), m_device, centre, w->mapToGlobal(centre), pixels,
            pixels * 12, Qt::NoModifier, phase, Qt::MouseEventSynthesizedBySystem);
    }
}

void TrackpadInput::button(bool pressed) {
    if (m_titan2)
        return;
    used();
    if (m_strokes) {
        if (pressed)
            emit strokeSubmit();
        return;
    }
    if (touchKeys())
        return;
    QWindow *w = window();
    if (!w)
        return;
    if (m_mode != QLatin1String("mouse")) {
        if (pressed) {
            stopGestures();
            if (m_navigation && focus() == kFocusShell)
                emit activated();
            else
                key(Qt::Key_Return, KEY_ENTER);
        }
        return;
    }
    m_buttons.setFlag(Qt::LeftButton, pressed);
    if (m_pos.isNull())
        m_pos = QPointF(w->width() / 2.0, w->height() / 2.0);
    QWindowSystemInterface::handleMouseEvent(
        w, ulong(m_clock.elapsed()), m_device, m_pos, w->mapToGlobal(m_pos), m_buttons,
        Qt::LeftButton, pressed ? QEvent::MouseButtonPress : QEvent::MouseButtonRelease);
}

// With the evdev code (+8, as xkb counts), which Wayland clients receive.
void TrackpadInput::key(int qtKey, int evdevCode) {
    QWindow *w = window();
    if (!w)
        return;
    const QString text = qtKey == Qt::Key_Return ? QStringLiteral("\r") : QString();
    QWindowSystemInterface::handleExtendedKeyEvent(w, QEvent::KeyPress, qtKey, Qt::NoModifier,
                                                   quint32(evdevCode + 8), 0, 0, text);
    QWindowSystemInterface::handleExtendedKeyEvent(w, QEvent::KeyRelease, qtKey, Qt::NoModifier,
                                                   quint32(evdevCode + 8), 0, 0, text);
}
