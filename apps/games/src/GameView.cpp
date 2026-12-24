#include "GameView.h"

#include <QDir>
#include <QJsonArray>
#include <QJsonDocument>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QStandardPaths>

namespace {

    const QString Pictures = QStringLiteral(":/qt/qml/MarathonApp/Games/pictures/");

    QByteArray    take(SgBytes bytes) {
        const QByteArray out(reinterpret_cast<const char *>(bytes.data), qsizetype(bytes.len));
        sg_free(bytes);
        return out;
    }

} // namespace

GameView::GameView(QQuickItem *parent)
    : QQuickPaintedItem(parent)
    , m_playback(Pictures) {
    setAcceptedMouseButtons(Qt::LeftButton);
    setFlag(ItemIsFocusScope, false);
    setOpaquePainting(true);
    const QString folder = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    sg_open(QDir::toNativeSeparators(folder + QStringLiteral("/sable-games")).toUtf8().constData());
}

GameView::~GameView() {
    sg_end(m_game);
}

void GameView::setGame(const QString &id) {
    if (m_id == id)
        return;
    sg_end(m_game);
    m_id   = id;
    m_game = id.isEmpty() ? nullptr : sg_new(id.toUtf8().constData(), quint32(qMax(0, m_option)));
    fit();
    Q_EMIT gameChanged();
    Q_EMIT extrasChanged();
    after();
}

void GameView::setOption(int option) {
    if (m_option == option)
        return;
    m_option = option;
    sg_option(m_game, quint32(qMax(0, option)));
    Q_EMIT optionChanged();
    after();
}

void GameView::setPlaying(bool playing) {
    if (m_playing == playing)
        return;
    m_playing = playing;
    if (!playing)
        sg_keep(m_game);
    Q_EMIT playingChanged();
    Q_EMIT extrasChanged();
}

QVariantList GameView::catalog() const {
    return QJsonDocument::fromJson(take(sg_catalog())).array().toVariantList();
}

QVariantList GameView::extras() const {
    QVariantList            out;
    const QList<QByteArray> lines = take(sg_extras(m_game)).split('\n');
    for (const QByteArray &line : lines) {
        const qsizetype space = line.indexOf(' ');
        if (space > 0) {
            out.append(QVariantMap{
                {QStringLiteral("id"), line.left(space).toInt()},
                {QStringLiteral("label"), QString::fromUtf8(line.mid(space + 1))},
            });
        }
    }
    return out;
}

void GameView::tick(qreal seconds) {
    if (m_playing && m_game) {
        sg_tick(m_game, float(seconds));
        after();
    }
}

void GameView::restart() {
    sg_restart(m_game);
    after();
}

void GameView::act(int id) {
    sg_act(m_game, quint32(id));
    after();
}

bool GameView::back() {
    const bool inside = m_game && sg_back(m_game);
    after();
    return inside;
}

void GameView::tilt(qreal x, qreal y) {
    sg_tilt(m_game, float(x), float(y));
}

void GameView::keep() {
    sg_keep(m_game);
}

void GameView::paint(QPainter *painter) {
    const qreal u = unit();
    if (!m_game || u <= 0) {
        painter->fillRect(boundingRect(), Qt::black);
        return;
    }
    painter->scale(u, u);
    m_playback.play(*painter, take(sg_draw(m_game)));
}

// The core works in units of which the short side has 360.
qreal GameView::unit() const {
    return qMin(width(), height() * 1.25) / 360.0;
}

void GameView::fit() {
    const qreal u = unit();
    if (u > 0)
        sg_resize(m_game, float(width() / u), float(height() / u));
}

// After anything that may have changed the game.
void GameView::after() {
    const bool live = m_game && sg_live(m_game);
    if (live != m_live) {
        m_live = live;
        Q_EMIT liveChanged();
    }
    if (m_game) {
        const quint32 asks = sg_asks(m_game);
        if (asks & 1)
            Q_EMIT pauseAsked();
        if (asks & 2)
            Q_EMIT menuAsked();
        const float strength = sg_buzz(m_game);
        if (strength > 0)
            Q_EMIT felt(strength);
    }
    update();
}

void GameView::keyPressEvent(QKeyEvent *event) {
    if (event->modifiers() & (Qt::ControlModifier | Qt::MetaModifier)) {
        event->ignore();
        return;
    }
    const bool used =
        m_game && m_playing && sg_key(m_game, quint32(event->key()), true, event->isAutoRepeat());
    // A step of the trackpad that nothing takes would leave the app.
    const bool arrow = event->key() >= Qt::Key_Left && event->key() <= Qt::Key_Down;
    event->setAccepted(used || (m_playing && arrow));
    if (used)
        after();
}

void GameView::keyReleaseEvent(QKeyEvent *event) {
    if (m_game && !event->isAutoRepeat()) {
        event->setAccepted(sg_key(m_game, quint32(event->key()), false, false));
        after();
    }
}

void GameView::touch(quint32 phase, const QPointF &at) {
    const qreal u = unit();
    if (m_game && m_playing && u > 0) {
        sg_touch(m_game, phase, float(at.x() / u), float(at.y() / u));
        after();
    }
}

void GameView::mousePressEvent(QMouseEvent *event) {
    forceActiveFocus();
    setKeepMouseGrab(true);
    touch(0, event->position());
}

void GameView::mouseMoveEvent(QMouseEvent *event) {
    touch(1, event->position());
}

void GameView::mouseReleaseEvent(QMouseEvent *event) {
    setKeepMouseGrab(false);
    touch(2, event->position());
}

void GameView::mouseUngrabEvent() {
    touch(3, {});
}

void GameView::geometryChange(const QRectF &now, const QRectF &old) {
    QQuickPaintedItem::geometryChange(now, old);
    if (now.size() != old.size()) {
        fit();
        after();
    }
}

GameIcon::GameIcon(QQuickItem *parent)
    : QQuickPaintedItem(parent)
    , m_playback(Pictures) {
    connect(this, &GameIcon::gameChanged, this, [this] { update(); });
}

void GameIcon::paint(QPainter *painter) {
    painter->scale(width() / 100.0, height() / 100.0);
    m_playback.play(*painter, take(sg_icon(m_id.toUtf8().constData())));
}
