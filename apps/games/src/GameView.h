#pragma once

#include "Core.h"
#include "Playback.h"

#include <QQuickPaintedItem>
#include <QVariant>
#include <QtQmlIntegration>

// One game on screen. It takes keys while it has the focus, and touches.
class GameView : public QQuickPaintedItem {
    Q_OBJECT
    QML_ELEMENT
    // Which game, by its id; changing it starts that game.
    Q_PROPERTY(QString game READ game WRITE setGame NOTIFY gameChanged)
    Q_PROPERTY(int option READ option WRITE setOption NOTIFY optionChanged)
    // Whether the clock runs: false under a menu.
    Q_PROPERTY(bool playing READ playing WRITE setPlaying NOTIFY playingChanged)
    // Whether time passing changes anything, so frames are wanted.
    Q_PROPERTY(bool live READ live NOTIFY liveChanged)
    // Every game there is, as core/src/catalog.rs has it.
    Q_PROPERTY(QVariantList catalog READ catalog CONSTANT)
    // What the game adds to the pause menu: {id, label}.
    Q_PROPERTY(QVariantList extras READ extras NOTIFY extrasChanged)

  public:
    explicit GameView(QQuickItem *parent = nullptr);
    ~GameView() override;

    QString game() const {
        return m_id;
    }
    void setGame(const QString &id);
    int  option() const {
        return m_option;
    }
    void setOption(int option);
    bool playing() const {
        return m_playing;
    }
    void setPlaying(bool playing);
    bool live() const {
        return m_live;
    }
    QVariantList     catalog() const;
    QVariantList     extras() const;

    Q_INVOKABLE void tick(qreal seconds);
    Q_INVOKABLE void restart();
    Q_INVOKABLE void act(int id);
    // Out of the game's own screens; false when it was not in one.
    Q_INVOKABLE bool back();
    // How the phone is held, in g, across and down the screen.
    Q_INVOKABLE void tilt(qreal x, qreal y);
    // Writes down what should be there next time.
    Q_INVOKABLE void keep();

    void             paint(QPainter *painter) override;

  Q_SIGNALS:
    void gameChanged();
    void optionChanged();
    void playingChanged();
    void liveChanged();
    void extrasChanged();
    void pauseAsked();
    void menuAsked();
    void felt(qreal strength);

  protected:
    void keyPressEvent(QKeyEvent *event) override;
    void keyReleaseEvent(QKeyEvent *event) override;
    void mousePressEvent(QMouseEvent *event) override;
    void mouseMoveEvent(QMouseEvent *event) override;
    void mouseReleaseEvent(QMouseEvent *event) override;
    void mouseUngrabEvent() override;
    void geometryChange(const QRectF &now, const QRectF &old) override;

  private:
    qreal      unit() const;
    void       after();
    void       touch(quint32 phase, const QPointF &at);
    void       fit();

    QString    m_id;
    int        m_option  = 0;
    bool       m_playing = true;
    bool       m_live    = false;
    SgSession *m_game    = nullptr;
    Playback   m_playback;
};

// A game's picture, for the list.
class GameIcon : public QQuickPaintedItem {
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QString game MEMBER m_id NOTIFY gameChanged)

  public:
    explicit GameIcon(QQuickItem *parent = nullptr);
    void paint(QPainter *painter) override;

  Q_SIGNALS:
    void gameChanged();

  private:
    QString  m_id;
    Playback m_playback;
};
