import QtTest
import ".."

// Notes in the Work space: kept, and apart from the other Notes.
TestCase {
    id: suite

    name: "WorkStore"

    function make() {
        const component = Qt.createComponent("../WorkStore.qml");
        return createTemporaryObject(component, suite);
    }

    function test_keepsWhatItIsGiven() {
        const first = make();
        const json = '{"note":"it\'s ' + Date.now() + '"}';
        first.value = json;
        compare(make().value, json);
    }
}
