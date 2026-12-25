// SableOS's controls where an app asks Silica for its own, on a page as
// Settings has them. SABLE_SHOT=FILE keeps a picture.
#include "../sablesilica.h"

#include <QGuiApplication>
#include <QQuickItem>
#include <QQuickView>
#include <QTest>

#include <algorithm>

static QList<QQuickItem *> named(QQuickItem *in, const QString &name) {
    QList<QQuickItem *> found;
    if (in->objectName() == name)
        found << in;
    for (QQuickItem *child : in->childItems())
        found << named(child, name);
    return found;
}

class TestSableSilica : public QObject {
    Q_OBJECT
  private slots:
    void controls() {
        QQuickView view;
        new SableSilica(view.engine());
        view.setResizeMode(QQuickView::SizeRootObjectToView);
        view.resize(720, 720);
        view.setSource(QUrl::fromLocalFile(QFINDTESTDATA("Page.qml")));
        QCOMPARE(view.errors(), QList<QQmlError>());
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        QQuickItem *root = view.rootObject();
        QTRY_COMPARE(root->property("ready").toBool(), true);

        const auto toggles = named(root, "sableToggle");
        QCOMPARE(toggles.size(), 4);
        QCOMPARE(named(root, "sableHandle").size(), 1);
        QCOMPARE(named(root, "sableProgress").size(), 1);
        const auto shown = [root](const char *name) {
            const auto items = named(root, QLatin1String(name));
            return std::count_if(items.begin(), items.end(),
                                 [](QQuickItem *item) { return item->isVisible(); });
        };
        QCOMPARE(shown("sableCheck"), 2);
        QCOMPARE(shown("sableCheckMark"), 1);
        QCOMPARE(shown("sableDot"), 1);
        if (const QString shot = qEnvironmentVariable("SABLE_SHOT"); !shot.isEmpty()) {
            QTest::qWait(400);
            view.grabWindow().save(shot);
        }

        // A tap on the row turns the switch.
        QCOMPARE(toggles[0]->property("on").toBool(), false);
        const QPointF at = toggles[0]->mapToScene({5, 5});
        QTest::mouseClick(&view, Qt::LeftButton, {}, at.toPoint() - QPoint(300, 0));
        QCOMPARE(toggles[0]->property("on").toBool(), true);

        // The arrow goes back a page.
        bool back = false;
        for (QQuickItem *arrow : named(root, "sableArrow"))
            back |= arrow->isVisible() && arrow->property("direction").toInt() == -1;
        QVERIFY(back);
        QTest::mouseClick(&view, Qt::LeftButton, {}, QPoint(30, 50));
        QTRY_COMPARE(root->property("depth").toInt(), 1);
    }
};

QTEST_MAIN(TestSableSilica)
#include "main.moc"
