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

        // The title is at the left, clear of the arrow and level with it.
        const auto titles = named(root, "sableTitle");
        QCOMPARE(titles.size(), 1);
        const QRectF title =
            titles[0]->mapRectToScene({0, 0, titles[0]->width(), titles[0]->height()});
        QVERIFY(title.left() < 120);
        for (QQuickItem *arrow : named(root, "sableArrow")) {
            QQuickItem *mark = arrow->childItems().constFirst();
            if (!arrow->isVisible() || arrow->property("direction").toInt() != -1)
                continue;
            const QRectF at = mark->mapRectToScene({0, 0, mark->width(), mark->height()});
            QVERIFY(at.right() < title.left());
            QVERIFY(qAbs(at.center().y() - title.center().y()) < 3);
        }

        // A heading's band is as wide as the page.
        QCOMPARE(named(root, "sableHeading").constFirst()->width(), root->width());

        // What is chosen is at the end of its row; under the name if it is long.
        const auto values = named(root, "sableValue");
        QCOMPARE(values.size(), 2);
        QVERIFY(values[0]->x() > root->width() / 2);
        QCOMPARE(values[0]->y(), 0);
        QCOMPARE(values[1]->x(), 0);
        QVERIFY(values[1]->y() > 0);

        // The arrow goes back a page.
        bool back = false;
        for (QQuickItem *arrow : named(root, "sableArrow"))
            back |= arrow->isVisible() && arrow->property("direction").toInt() == -1;
        QVERIFY(back);
        QTest::mouseClick(&view, Qt::LeftButton, {}, QPoint(30, 50));
        QTRY_COMPARE(root->property("depth").toInt(), 1);

        // A dialog's two answers.
        const auto press = [&](const char *name) {
            QMetaObject::invokeMethod(root, "ask");
            QTRY_COMPARE(root->property("ready").toBool(), true);
            QQuickItem *answer = named(root, QLatin1String(name)).constFirst();
            QTest::mouseClick(
                &view, Qt::LeftButton, {},
                answer->mapToScene({answer->width() / 2, answer->height() / 2}).toPoint());
            QTRY_COMPARE(root->property("depth").toInt(), 1);
        };
        press("dialogCancel");
        QCOMPARE(root->property("accepted").toInt(), 0);
        press("dialogAccept");
        QCOMPARE(root->property("accepted").toInt(), 1);
    }
};

QTEST_MAIN(TestSableSilica)
#include "main.moc"
