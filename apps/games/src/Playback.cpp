#include "Playback.h"

#include <QFontMetricsF>
#include <QGuiApplication>
#include <QPainter>
#include <QPainterPath>
#include <QtMath>

#include <cstring>

namespace {

    enum Op : quint32 {
        Box = 1,
        Oval,
        Outline,
        Line,
        Text,
        Save,
        Restore,
        Move,
        Scale,
        Turn,
        Clip,
        Opacity,
        Picture,
        Arc,
        Paragraph,
        ClipOutline,
        Lighten,
        Matrix,
        Run,
    };

    // Reads the words in order; past the end everything is 0, so a cut list draws
    // what it has.
    class Words {
      public:
        explicit Words(const QByteArray &from)
            : m_at(from.constData())
            , m_end(m_at + from.size()) {}
        bool atEnd() const {
            return m_end - m_at < 4;
        }
        quint32 word() {
            quint32 v = 0;
            if (!atEnd())
                std::memcpy(&v, m_at, 4);
            m_at += atEnd() ? 0 : 4;
            return v;
        }
        qreal num() {
            const quint32 bits = word();
            float         f;
            std::memcpy(&f, &bits, 4);
            return qIsFinite(f) ? qreal(f) : 0.0;
        }
        QRectF rect() {
            const qreal x = num(), y = num(), w = num(), h = num();
            return {x, y, w, h};
        }
        QPointF point() {
            const qreal x = num(), y = num();
            return {x, y};
        }
        QColor color() {
            return QColor::fromRgba(word());
        }
        QString string() {
            const qsizetype size = qMin<qsizetype>(word(), m_end - m_at);
            const QString   out  = QString::fromUtf8(m_at, size);
            m_at += qMin<qsizetype>((size + 3) / 4 * 4, m_end - m_at);
            return out;
        }
        QBrush paint() {
            switch (word()) {
                case 1: {
                    const QPointF   from = point(), to = point();
                    QLinearGradient g(from, to);
                    stops(g);
                    return g;
                }
                case 2: {
                    const QPointF   centre = point();
                    QRadialGradient g(centre, qMax(num(), 0.001));
                    stops(g);
                    return g;
                }
                default: return color();
            }
        }
        QPen pen(const QBrush &brush) {
            const qreal width = num();
            const bool  round = word();
            const qreal on = num(), off = num();
            if (width <= 0)
                return Qt::NoPen;
            QPen pen(brush, width, Qt::SolidLine, round ? Qt::RoundCap : Qt::FlatCap,
                     round ? Qt::RoundJoin : Qt::MiterJoin);
            if (on > 0)
                pen.setDashPattern({on / width, off / width});
            return pen;
        }
        QPainterPath path() {
            QPainterPath p;
            for (quint32 n = word(); n > 0 && !atEnd(); --n) {
                switch (word()) {
                    case 0: p.moveTo(point()); break;
                    case 1: p.lineTo(point()); break;
                    case 2: {
                        const QPointF by = point(), to = point();
                        p.quadTo(by, to);
                        break;
                    }
                    case 3: {
                        const QPointF a = point(), b = point(), to = point();
                        p.cubicTo(a, b, to);
                        break;
                    }
                    case 5: p.addEllipse(rect()); break;
                    default: p.closeSubpath();
                }
            }
            return p;
        }

      private:
        void stops(QGradient &g) {
            QGradientStops out;
            for (quint32 n = word(); n > 0 && !atEnd(); --n) {
                const qreal at = qBound(0.0, num(), 1.0);
                out.append({at, color()});
            }
            g.setStops(out);
        }

        const char *m_at;
        const char *m_end;
    };

    QFont face(bool bold, bool mono) {
        QFont font = QGuiApplication::font();
        if (mono) {
            font.setFamily(QStringLiteral("monospace"));
            font.setStyleHint(QFont::Monospace);
        }
        // Sizes are in design units, and QFont's in whole pixels: set it large and
        // scale the painter instead.
        font.setPixelSize(64);
        font.setWeight(bold ? QFont::Bold : QFont::Normal);
        font.setHintingPreference(QFont::PreferNoHinting);
        return font;
    }

} // namespace

const QImage &Playback::picture(const QString &name) {
    auto it = m_loaded.find(name);
    if (it == m_loaded.end()) {
        QImage image(m_pictures + name);
        if (!image.isNull())
            image.convertTo(QImage::Format_ARGB32_Premultiplied);
        it = m_loaded.insert(name, image);
    }
    return *it;
}

void Playback::play(QPainter &painter, const QByteArray &steps) {
    painter.setRenderHints(QPainter::Antialiasing | QPainter::TextAntialiasing |
                           QPainter::SmoothPixmapTransform);
    Words in(steps);
    int   saved = 0;
    // A shape's paint, then its pen: filled, or only its outline.
    const auto dress = [&] {
        const QBrush brush = in.paint();
        const QPen   pen   = in.pen(brush);
        painter.setPen(pen);
        painter.setBrush(pen.style() == Qt::NoPen ? brush : QBrush(Qt::NoBrush));
    };
    while (!in.atEnd()) {
        switch (in.word()) {
            case Box: {
                const QRectF r      = in.rect();
                const qreal  corner = in.num();
                dress();
                if (corner > 0)
                    painter.drawRoundedRect(r, qMin(corner, r.width() / 2),
                                            qMin(corner, r.height() / 2));
                else
                    painter.drawRect(r);
                break;
            }
            case Oval: {
                const QRectF r = in.rect();
                dress();
                painter.drawEllipse(r);
                break;
            }
            case Outline: {
                const QPainterPath p = in.path();
                dress();
                painter.drawPath(p);
                break;
            }
            case Line: {
                const QPointF a = in.point(), b = in.point();
                painter.setPen(in.pen(in.color()));
                painter.drawLine(a, b);
                break;
            }
            case Text: {
                const QPointF at   = in.point();
                const qreal   size = in.num(), width = in.num(), spacing = in.num();
                const quint32 look = in.word(), align = in.word();
                const QColor  color = in.color();
                QString       text  = in.string();
                const qreal   s     = size / 64.0;
                if (s <= 0)
                    break;
                QFont font = face(look & 1, look & 2);
                if (spacing != 0)
                    font.setLetterSpacing(QFont::AbsoluteSpacing, spacing / s);
                const QFontMetricsF metrics(font);
                if (width > 0)
                    text = metrics.elidedText(text, Qt::ElideRight, width / s);
                const qreal wide = metrics.horizontalAdvance(text);
                const qreal x    = align == 1 ? -wide / 2 : align == 2 ? -wide : 0;
                painter.save();
                painter.translate(at);
                painter.scale(s, s);
                painter.setFont(font);
                painter.setPen(color);
                // Centred on the capitals, not on the line, which sits low.
                painter.drawText(QPointF(x, metrics.capHeight() / 2), text);
                painter.restore();
                break;
            }
            case Run: {
                QPointF     at  = in.point();
                const qreal end = at.x() + in.num(), gap = in.num();
                for (quint32 n = in.word(); n > 0 && !in.atEnd(); --n) {
                    const qreal   size = in.num(), spacing = in.num();
                    const bool    bold  = in.word();
                    const QColor  color = in.color();
                    const QString all   = in.string();
                    const qreal   s = size / 64.0, room = end - at.x();
                    if (s <= 0 || all.isEmpty() || room < size)
                        continue;
                    QFont font = face(bold, false);
                    font.setLetterSpacing(QFont::AbsoluteSpacing, spacing / s);
                    const QFontMetricsF metrics(font);
                    const QString       text = metrics.elidedText(all, Qt::ElideRight, room / s);
                    painter.save();
                    painter.translate(at);
                    painter.scale(s, s);
                    painter.setFont(font);
                    painter.setPen(color);
                    painter.drawText(QPointF(0, metrics.capHeight() / 2), text);
                    painter.restore();
                    at.rx() += metrics.horizontalAdvance(text) * s + gap;
                }
                break;
            }
            case Paragraph: {
                const QRectF  r     = in.rect();
                const qreal   size  = in.num();
                const bool    bold  = in.word();
                const quint32 align = in.word();
                const QColor  color = in.color();
                const QString text  = in.string();
                const qreal   s     = size / 64.0;
                if (s <= 0)
                    break;
                painter.save();
                painter.translate(r.topLeft());
                painter.scale(s, s);
                painter.setFont(face(bold, false));
                painter.setPen(color);
                const int side = align == 1 ? Qt::AlignHCenter :
                    align == 2              ? Qt::AlignRight :
                                              Qt::AlignLeft;
                painter.drawText(QRectF(0, 0, r.width() / s, r.height() / s),
                                 side | Qt::AlignTop | Qt::TextWordWrap, text);
                painter.restore();
                break;
            }
            case Save:
                painter.save();
                ++saved;
                break;
            case Restore:
                if (saved > 0) {
                    painter.restore();
                    --saved;
                }
                break;
            case Move: painter.translate(in.point()); break;
            case Scale: {
                const QPointF by = in.point();
                painter.scale(by.x(), by.y());
                break;
            }
            case Turn: {
                const qreal   degrees = in.num();
                const QPointF about   = in.point();
                painter.translate(about);
                painter.rotate(degrees);
                painter.translate(-about);
                break;
            }
            case Matrix: {
                const qreal   a = in.num(), b = in.num(), c = in.num(), d = in.num();
                const QPointF by = in.point();
                painter.setWorldTransform(QTransform(a, b, c, d, by.x(), by.y()), true);
                break;
            }
            case Clip: painter.setClipRect(in.rect(), Qt::IntersectClip); break;
            case ClipOutline: painter.setClipPath(in.path(), Qt::IntersectClip); break;
            case Opacity: painter.setOpacity(painter.opacity() * in.num()); break;
            case Lighten: painter.setCompositionMode(QPainter::CompositionMode_Plus); break;
            case Picture: {
                const QRectF  from = in.rect(), to = in.rect();
                const qreal   alpha = in.num();
                const QImage &image = picture(in.string());
                if (image.isNull())
                    break;
                const qreal was = painter.opacity();
                painter.setOpacity(was * alpha);
                painter.drawImage(to, image, from.isEmpty() ? QRectF(image.rect()) : from);
                painter.setOpacity(was);
                break;
            }
            case Arc: {
                const QRectF r    = in.rect();
                const qreal  from = in.num(), sweep = in.num();
                const bool   pie = in.word();
                dress();
                // Qt counts sixteenths of a degree, the other way round.
                const int a = qRound(-from * 16), span = qRound(-sweep * 16);
                if (pie)
                    painter.drawPie(r, a, span);
                else
                    painter.drawArc(r, a, span);
                break;
            }
            default:
                // A step this doesn't know: what follows can't be read.
                while (saved-- > 0)
                    painter.restore();
                return;
        }
    }
    while (saved-- > 0)
        painter.restore();
}
