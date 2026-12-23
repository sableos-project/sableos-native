pragma ComponentBehavior: Bound

import QtQuick
import Sailfish.Silica 1.0
import Marathon.Silica 1.0
import Nemo.Configuration 1.0
import "pages"
import "cover"
import "sable"

ApplicationWindow {
    id: app
    appId: "calculator"

    // SableOS's pages (sable/); Marathon's own without.
    property bool sable: true
    property var viewStore: ConfigurationValue {
        key: "/apps/calculator/view"
        defaultValue: "basic"
    }
    property var unitStore: ConfigurationValue {
        key: "/apps/calculator/unit"
        defaultValue: "length/m"
    }

    // A sum worked out on SableOS's page, for the list, the cover and "ans".
    function keep(sum, value) {
        calc.lastExpression = sum;
        calc.lastResult = "= " + calc.fmt(value);
        calc.lastAnswer = value;
        calc.display = String(value);
        calc.newNumber = true;
        calc.history = calc.history.concat([
            {
                expression: sum,
                result: calc.lastResult,
                value: value
            }
        ]).slice(-30);
    }

    property var modeStore: ConfigurationValue {
        key: "/apps/calculator/scientific"
        defaultValue: true
    }
    property var historyStore: ConfigurationValue {
        key: "/apps/calculator/history"
        defaultValue: "[]"
    }
    property bool _restored: false
    property Calculator calc: Calculator {
        onHistoryChanged: {
            if (app._restored)
                app.historyStore.value = JSON.stringify(history);
        }
    }

    Component.onCompleted: {
        try {
            const saved = JSON.parse(historyStore.value);
            if (Array.isArray(saved))
                calc.history = saved;
        } catch (e) {
            historyStore.value = "[]";
        }
        _restored = true;
    }

    CalculatorActions {
        calc: app.calc
    }

    cover: Component {
        CalculatorCover {
            calc: app.calc
        }
    }

    initialPage: sable ? sableSums : marathonKeys

    Component {
        id: sableSums

        SumPage {
            app: app
            view: app.viewStore.value
            onViewChanged: app.viewStore.value = view
        }
    }
    Component {
        id: marathonKeys

        CalculatorPage {
            calc: app.calc
            scientific: app.modeStore.value
            onScientificChanged: app.modeStore.value = scientific
        }
    }
}
