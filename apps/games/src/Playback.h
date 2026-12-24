#pragma once

#include <QByteArray>
#include <QHash>
#include <QImage>
#include <QString>

class QPainter;

// Draws the list of steps core/src/canvas.rs writes.
class Playback {
  public:
    // `pictures` is the folder pictures are named in.
    explicit Playback(QString pictures)
        : m_pictures(std::move(pictures)) {}
    void play(QPainter &painter, const QByteArray &steps);

  private:
    const QImage          &picture(const QString &name);

    QString                m_pictures;
    QHash<QString, QImage> m_loaded;
};
