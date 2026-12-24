// Plays a game from a script and saves what it draws, for looking at and for
// the user guide:  shot PICTURES OUT.png GAME [WxH] [step ...]
// A step is a key's name or letter, t0.5 (seconds), tap:x,y or o1 (option).
#include "../../src/Core.h"
#include "../../src/Playback.h"

#include <QGuiApplication>
#include <QImage>
#include <QPainter>

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    QStringList     args     = app.arguments().mid(1);
    const QString   pictures = args.takeFirst(), out = args.takeFirst(), id = args.takeFirst();
    QSize           size(720, 604);
    if (!args.isEmpty() && args.first().contains(QLatin1Char('x')) &&
        args.first().at(0).isDigit()) {
        const QStringList wh = args.takeFirst().split(QLatin1Char('x'));
        size                 = {wh[0].toInt(), wh[1].toInt()};
    }
    sg_open(qgetenv("GAMES_DATA").constData());
    if (id.startsWith(QLatin1String("icon:"))) {
        QImage image(100, 100, QImage::Format_ARGB32_Premultiplied);
        image.fill(Qt::black);
        QPainter      painter(&image);
        const SgBytes steps = sg_icon(id.mid(5).toUtf8().constData());
        Playback(pictures).play(
            painter, QByteArray(reinterpret_cast<const char *>(steps.data), qsizetype(steps.len)));
        return image.save(out) ? 0 : 1;
    }
    int option = 0;
    if (!args.isEmpty() && args.first().startsWith(QLatin1Char('o')))
        option = args.takeFirst().mid(1).toInt();
    SgSession *game = sg_new(id.toUtf8().constData(), quint32(option));
    if (!game)
        return 2;
    const qreal u = qMin<qreal>(size.width(), size.height() * 1.25) / 360.0;
    sg_resize(game, float(size.width() / u), float(size.height() / u));
    const QHash<QString, int> keys{{"up", Qt::Key_Up},         {"down", Qt::Key_Down},
                                   {"left", Qt::Key_Left},     {"right", Qt::Key_Right},
                                   {"enter", Qt::Key_Return},  {"space", Qt::Key_Space},
                                   {"del", Qt::Key_Backspace}, {"tab", Qt::Key_Tab}};
    for (const QString &step : std::as_const(args)) {
        if (step.startsWith(QLatin1String("tap:"))) {
            const QStringList at = step.mid(4).split(QLatin1Char(','));
            sg_touch(game, 0, at[0].toFloat(), at[1].toFloat());
            sg_touch(game, 2, at[0].toFloat(), at[1].toFloat());
        } else if (step.startsWith(QLatin1Char('t')) && step.size() > 1 &&
                   step != QLatin1String("tab")) {
            for (qreal left = step.mid(1).toDouble(); left > 0; left -= 1 / 60.0)
                sg_tick(game, 1 / 60.0f);
        } else {
            const bool    hold = step.startsWith(QLatin1Char('+')),
                          lift = step.startsWith(QLatin1Char('-'));
            const QString name = hold || lift ? step.mid(1) : step;
            const int     code = keys.value(name, name.at(0).toUpper().unicode());
            if (!lift)
                sg_key(game, quint32(code), true, false);
            if (!hold)
                sg_key(game, quint32(code), false, false);
        }
    }
    QImage   image(size, QImage::Format_RGB32);
    QPainter painter(&image);
    painter.scale(u, u);
    const SgBytes steps = sg_draw(game);
    Playback      playback(pictures);
    playback.play(painter,
                  QByteArray(reinterpret_cast<const char *>(steps.data), qsizetype(steps.len)));
    painter.end();
    sg_free(steps);
    return image.save(out) ? 0 : 1;
}
