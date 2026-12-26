import QtQuick
import QtTest
import "../ui"
import "Phones.js" as Phones

// The design unit on every phone SableOS is for: run.sh writes Phones.js from
// the devices' manifests, so a phone added there is tested here.
TestCase {
    id: testCase

    name: "ScreenUnits"

    Component {
        id: unitsComponent

        ScreenUnits {}
    }

    function make(across, down, dpi, size) {
        return createTemporaryObject(unitsComponent, testCase, {
            across: across,
            down: down,
            dpi: dpi,
            size: size
        });
    }

    function test_aUnitIsThePhonesDpi_data() {
        return Phones.phones.map(p => Object.assign({
                tag: p.id
            }, p));
    }
    function test_aUnitIsThePhonesDpi(phone) {
        const units = make(phone.width, phone.height, phone.dpi, 1);
        fuzzyCompare(units.u, phone.dpi / 160, 0.001);
        compare(Math.round(units.unitsAcross), phone.across);
        verify(units.unitsAcross >= 400, "the design's pages need 400 units");
        compare(units.tall, phone.height > phone.width * 1.2);
        compare(units.wide, phone.across >= 520);
    }

    function test_theInterfaceSizeCounts() {
        fuzzyCompare(make(720, 720, 280, 1.1).u, 1.925, 0.001);
    }

    // So large that the bars would run together: the units give way.
    function test_atLeastTheFewestUnits() {
        const units = make(720, 720, 280, 1.5);
        compare(units.unitsAcross, units.fewest);
        compare(make(360, 720, 280, 1).unitsAcross, units.fewest);
    }

    function test_withoutADpiThePageIsTheDesigns() {
        fuzzyCompare(make(824, 824, 0, 1).u, 2, 0.001);
    }
}
