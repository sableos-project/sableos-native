// SableOS's controls in place of Silica's glowing dots: whoever loads
// Sailfish.Silica's Switch, Slider and so on gets the file of that name in
// this directory. Silica itself, a library of Marathon's image, stays as it is.
#pragma once

#include <QFile>
#include <QQmlAbstractUrlInterceptor>
#include <QQmlEngine>

class SableSilica : public QObject, public QQmlAbstractUrlInterceptor {
  public:
    explicit SableSilica(QQmlEngine *engine)
        : QObject(engine) {
        engine->addUrlInterceptor(this);
    }

    // On Qt's type loader thread too: reads nothing that changes.
    QUrl intercept(const QUrl &url, DataType type) override {
        const QString path = url.path();
        if (type != QmlFile || !path.contains(QLatin1String("/Sailfish/Silica/")))
            return url;
        const QString own = QStringLiteral(":/sable/silica/") + url.fileName();
        return QFile::exists(own) ? QUrl(QStringLiteral("qrc") + own) : url;
    }
};
