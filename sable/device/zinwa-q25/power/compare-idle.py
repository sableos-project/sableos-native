#!/usr/bin/env python3
"""Compare matched Q25 idle endpoints; never extrapolate instantaneous current."""
import argparse
from collections import defaultdict
from pathlib import Path
import math
import sys


class InvalidInterval(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise InvalidInterval(message)


def parse(path):
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    require(lines and lines.count("=== SableOS Q25 idle snapshot v1 ===") == 1,
            f"{path}: missing or repeated snapshot header")
    require(lines.count("=== snapshot complete ===") == 1
            and lines[-1] == "=== snapshot complete ===", f"{path}: incomplete snapshot")
    data = {}
    for line in lines:
        if line.startswith("metric.") and "=" in line:
            key, value = line[7:].split("=", 1)
            require(key not in data, f"{path}: duplicate metric {key}")
            data[key] = value
    return data


def number(data, key):
    try:
        return int(data[key])
    except (KeyError, ValueError):
        return None


def matched_delta(start, end, key):
    a, b = number(start, key), number(end, key)
    return None if a is None or b is None else b - a


def interval(start, end):
    for key in ("boot_id", "kernel", "IMAGE_ID", "IMAGE_VERSION", "SABLE_COMMIT"):
        require(start.get(key) and start.get(key) == end.get(key),
                f"{key} missing or differs: reboot or image change invalidates the run")
    require(start["IMAGE_ID"] == "zinwa-q25", "not a Q25 snapshot")
    require(start.get("SABLE_Q25_BASE") == end.get("SABLE_Q25_BASE"), "base changed")
    try:
        elapsed = float(end["uptime"].split()[0]) - float(start["uptime"].split()[0])
    except (KeyError, ValueError, IndexError):
        raise InvalidInterval("uptime unavailable") from None
    require(math.isfinite(elapsed) and elapsed >= 3600, "need at least 60 minutes on the same boot")
    epoch_delta = matched_delta(start, end, "epoch")
    require(epoch_delta is not None and abs(epoch_delta - elapsed) <= 120,
            "wall time and uptime disagree by more than 120 seconds")
    battery = sorted(k[:-5] for k, v in start.items()
                     if k.startswith("supply.") and k.endswith(".type") and v == "Battery")
    require(len(battery) == 1, "need one unambiguous battery in the start snapshot")
    prefix = battery[0]
    require(end.get(prefix + ".type") == "Battery", "battery identity changed")
    for data in (start, end):
        require(data.get(prefix + ".status") == "Discharging", "battery is not discharging at both endpoints")
        require(not any(k.startswith("supply.") and k.endswith(".online")
                        and not k.startswith(prefix + ".") and v == "1"
                        for k, v in data.items()), "a power supply reported online; unplug and repeat")
    charge_delta = matched_delta(start, end, prefix + ".charge_now")
    energy_delta = matched_delta(start, end, prefix + ".energy_now")
    capacity_delta = matched_delta(start, end, prefix + ".capacity")
    for data in (start, end):
        capacity = number(data, prefix + ".capacity")
        require(capacity is None or 0 <= capacity <= 100, "invalid battery percentage")
        for key in ("charge_now", "energy_now"):
            gauge = number(data, prefix + "." + key)
            require(gauge is None or gauge >= 0, f"invalid {key}")
    if charge_delta is not None:
        require(charge_delta <= 0, "charge_now increased; charging or gauge recalibration suspected")
    if energy_delta is not None:
        require(energy_delta <= 0, "energy_now increased; charging or gauge recalibration suspected")
    require(charge_delta is not None or energy_delta is not None or capacity_delta is not None,
            "no comparable battery gauge measurement")
    return elapsed, prefix, charge_delta, energy_delta, capacity_delta


def summarize(start, end):
    elapsed, battery, charge_delta, energy_delta, capacity_delta = interval(start, end)
    hours = elapsed / 3600
    lines = [f"Image: {start['IMAGE_VERSION']} ({start['SABLE_COMMIT']})",
             f"Elapsed: {elapsed / 60:.2f} minutes",
             f"Battery: {battery.removeprefix('supply.')}",
             "Assumption: phone stayed unplugged and unattended throughout; endpoints cannot prove it."]
    if capacity_delta is not None:
        lines.append(f"Capacity: {start[battery + '.capacity']}% -> {end[battery + '.capacity']}% ({capacity_delta:+d} percentage points)")
    if charge_delta is not None:
        lines.append(f"Gauge charge used: {-charge_delta / 1000:.2f} mAh; average discharge: {-charge_delta / 1000 / hours:.2f} mA")
        if charge_delta == 0:
            lines.append("Zero gauge delta may indicate insufficient gauge resolution, not zero drain.")
    elif energy_delta is not None:
        lines.append("Average current unavailable: no comparable charge_now values.")
    if energy_delta is not None:
        lines.append(f"Gauge energy used: {-energy_delta / 1000:.2f} mWh; average power: {-energy_delta / 1000 / hours:.2f} mW")
    if charge_delta is None and energy_delta is None:
        lines.append("Only a coarse percentage comparison is available; no average current or power claimed.")
    for key in ("current_now", "current_avg", "voltage_now"):
        a, b = number(start, battery + "." + key), number(end, battery + "." + key)
        if a is not None and b is not None:
            units = "mV" if key == "voltage_now" else "mA"
            lines.append(f"Endpoint {key}: {a / 1000:.2f} -> {b / 1000:.2f} {units} (not interval average)")
    lines.append("Suspend counters (Doze does not require system suspend):")
    for key in ("suspend.success", "suspend.fail"):
        delta = matched_delta(start, end, key)
        if delta is not None:
            lines.append(f"  {key}: {delta:+d}" if delta >= 0 else f"  {key}: counter reset")
    by_state = defaultdict(int)
    for key in sorted(start):
        if not (key.startswith("idle.") and key.endswith(".time")):
            continue
        name_key = key[:-4] + "name"
        if start.get(name_key) != end.get(name_key) or not start.get(name_key):
            continue
        delta = matched_delta(start, end, key)
        if delta is not None and delta >= 0:
            by_state[start[name_key]] += delta
    if by_state:
        lines.append("CPU idle residency deltas (sum across matched CPUs; not wall time):")
        for name, microseconds in sorted(by_state.items()):
            lines.append(f"  {name}: {microseconds / 1e6:.2f} CPU-seconds")
    for title, prefix, endings in (
        ("IPv6 multicast counter deltas", "ipv6.", ()),
        ("Network packet counter deltas", "net.", (".rx_packets", ".tx_packets", ".multicast")),
        ("Wakeup source event deltas", "wake.", (".event_count", ".wakeup_count")),
    ):
        counters = []
        for key in start:
            if not key.startswith(prefix) or (endings and not key.endswith(endings)):
                continue
            if prefix == "wake." and start.get(key.rsplit(".", 1)[0] + ".name") != end.get(key.rsplit(".", 1)[0] + ".name"):
                continue
            delta = matched_delta(start, end, key)
            if delta is not None and delta > 0:
                label = start.get(key.rsplit(".", 1)[0] + ".name", key)
                counters.append((delta, key, label))
        if counters:
            lines.append(title + " (correlation only, not proof of drain):")
            for delta, key, label in sorted(counters, reverse=True)[:15]:
                lines.append(f"  {key} ({label}): +{delta}" if label != key else f"  {key}: +{delta}")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("start", type=Path)
    parser.add_argument("end", type=Path)
    args = parser.parse_args()
    try:
        print(summarize(parse(args.start), parse(args.end)))
    except (InvalidInterval, OSError) as exc:
        print(f"STOP: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
