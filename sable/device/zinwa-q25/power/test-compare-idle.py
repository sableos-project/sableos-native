#!/usr/bin/env python3
"""Synthetic endpoint regression tests; no device or special system access."""
import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("compare_idle", Path(__file__).with_name("compare-idle.py"))
comparison = importlib.util.module_from_spec(spec)
spec.loader.exec_module(comparison)


def snapshots():
    start = {
        "epoch": "100000",
        "uptime": "4000.0 12211.0",
        "boot_id": "same-boot",
        "kernel": "7.0.0-q25",
        "IMAGE_ID": "zinwa-q25",
        "IMAGE_VERSION": "26122901",
        "SABLE_COMMIT": "test-commit",
        "SABLE_Q25_BASE": "26122801",
        "supply.mt6358-battery.type": "Battery",
        "supply.mt6358-battery.status": "Discharging",
        "supply.mt6358-battery.charge_now": "2400000",
        "supply.mt6358-battery.capacity": "80",
        "supply.mt6358-battery.current_now": "-160000",
        "supply.usb.online": "0",
        "idle.cpu0.state0.name": "WFI",
        "idle.cpu0.state0.time": "1000000",
        "wake.wakeup0.name": "wlan",
        "wake.wakeup0.event_count": "10",
        "ipv6.snmp6.Icmp6InGroupMembQueries": "5",
    }
    end = dict(start)
    end.update({
        "epoch": "103600",
        "uptime": "7600.0 22433.0",
        "supply.mt6358-battery.charge_now": "2300000",
        "supply.mt6358-battery.capacity": "77",
        "supply.mt6358-battery.current_now": "-34000",
        "idle.cpu0.state0.time": "3001000000",
        "wake.wakeup0.event_count": "15",
        "ipv6.snmp6.Icmp6InGroupMembQueries": "12",
    })
    return start, end


class IdleComparisonTest(unittest.TestCase):
    def test_interval_uses_charge_not_instantaneous_current(self):
        start, end = snapshots()
        text = comparison.summarize(start, end)
        self.assertIn("average discharge: 100.00 mA", text)
        self.assertIn("80% -> 77%", text)
        self.assertIn("3000.00 CPU-seconds", text)
        self.assertIn("Icmp6InGroupMembQueries: +7", text)
        self.assertIn("wlan", text)
        self.assertIn("not interval average", text)

    def test_rejects_reboot_image_change_and_charging(self):
        for key, value in (
            ("boot_id", "other"),
            ("SABLE_COMMIT", "other"),
            ("IMAGE_VERSION", "other"),
            ("supply.usb.online", "1"),
            ("supply.mt6358-battery.status", "Charging"),
            ("supply.mt6358-battery.charge_now", "2500000"),
            ("supply.mt6358-battery.charge_now", "-1"),
            ("supply.mt6358-battery.capacity", "105"),
            ("uptime", "4001"),
            ("epoch", "100001"),
        ):
            with self.subTest(key=key, value=value):
                start, end = snapshots()
                end[key] = value
                with self.assertRaises(comparison.InvalidInterval):
                    comparison.summarize(start, end)

    def test_percentage_only_does_not_invent_average_current(self):
        start, end = snapshots()
        for data in (start, end):
            data.pop("supply.mt6358-battery.charge_now")
        text = comparison.summarize(start, end)
        self.assertIn("Only a coarse percentage comparison", text)
        self.assertNotIn("average discharge:", text)

    def test_no_duplicate_or_partial_snapshots(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "sample.log"
            header = "=== SableOS Q25 idle snapshot v1 ===\n"
            complete = "=== snapshot complete ===\n"
            path.write_text(header + "metric.epoch=100\n" + complete)
            self.assertEqual(comparison.parse(path), {"epoch": "100"})
            for bad in (header, header + "metric.epoch=100\nmetric.epoch=200\n" + complete,
                        header + complete + header + complete):
                path.write_text(bad)
                with self.assertRaises(comparison.InvalidInterval):
                    comparison.parse(path)


if __name__ == "__main__":
    unittest.main(verbosity=2)
