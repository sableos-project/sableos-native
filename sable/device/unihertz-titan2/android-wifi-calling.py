#!/usr/bin/env python3
"""Reads the log that android-wifi-calling.sh made: Android's messages to the
Titan 2's modem and back (MIPC), taken apart, without the owner's data.

    android-wifi-calling.py <log> <network before> <network after>
"""

import difflib
import re
import sys

MESSAGE = re.compile(r"(SEND|RECV) MSGID=([0-9a-f]+) \[(\w+)\], TXID=([0-9a-f]+).*?DUMP=\s*([0-9A-Fa-f]*)")
# Data, the interfaces, IMS and Wi-Fi calling whole, and of the rest the names.
GROUPS = {0x02, 0x03, 0x0A, 0x0B}
ALSO = {"SYS_AT_IND", "SYS_AT_REQ", "SYS_AT_CNF"}
OTHER = re.compile(r"(?i)EWIFI|EWFC|EIWL|EEPDG|EXFRM|EIMSCFG|netdagent|NetdAgent|onWfc|WfcHandler|WfcService|epdg|ipsec_mon|charon|strongswan|xfrm|ccmni\d+.*(up|down|mtu|addr)")
HARMLESS = re.compile(r"^(wlan\d|ims|sos|[a-z]+(_[a-z0-9]+)+)$")


def private(text):
    text = re.sub(r"(?i)\b(?:[0-9a-f]{2}:){5}[0-9a-f]{2}\b", "<mac>", text)
    text = re.sub(r"\b(?!0\.0\.0\.0|127\.)\d{1,3}(?:\.\d{1,3}){3}\b", "<ip>", text)
    text = re.sub(r"(?i)(?<![\w:])(?!fe80::/|ff00::/|::/)(?=[0-9a-f:]*:[0-9a-f:]*:)[0-9a-f:]{6,}(?![\w:])", "<ip6>", text)
    text = re.sub(r"(?i)(ssid[=: ]+)[^,;}]+", r"\1<name>", text)
    text = re.sub(r"\S+@\S+", "<address>", text)
    return re.sub(r"[+]?\d{7,}", "<number>", text)


def value(kind, data):
    """What a field holds, or its length alone where it may be the owner's."""
    if not data:
        return "empty"
    text = data.rstrip(b"\0")
    if text.isascii() and text.decode("ascii", "replace").isprintable() and len(text) > 2 and set(text) != {0x2A}:
        if re.match(r"[\r\n]*(AT)?\+E", text.decode()):  # a command or its answer
            return f'"{private(text.decode())}"'
        return f'"{text.decode()}"' if HARMLESS.match(text.decode()) else f"<text of {len(text)}>"
    if kind & 0x8000 or set(data) == {0x2A}:
        return f"<{len(data)} hidden>"
    if len(data) in (1, 2, 4):
        number = int.from_bytes(data, "little")
        return f"{number}" if number < 1 << 24 else f"{int.from_bytes(data, 'little', signed=True)}" if number >> 24 == 0xFF else "<4 bytes>"
    if len(data) in (6, 8) or 16 <= len(data) <= 24:  # the sizes of a network address, or a number
        return "all zero" if not any(data) else f"<{len(data)} bytes, starting {data[0]:02x}>"
    return data[:64].hex() + ("..." if len(data) > 64 else "")


def fields(payload):
    at, found = 0, []
    while at + 4 <= len(payload):
        kind, length = (int.from_bytes(payload[at + i : at + i + 2], "little") for i in (0, 2))
        if length == 0:  # an array follows, as fields of their own
            found.append(f"{kind & 0x7FFF:04x}{'p' if kind & 0x8000 else ''}=array {payload[at + 4 : at + 16].hex()}")
            at += 16
            continue
        data = payload[at + 4 : at + 4 + length]
        mark = "" if len(data) == length else " (cut)"
        found.append(f"{kind & 0x7FFF:04x}{'p' if kind & 0x8000 else ''}[{length}]={value(kind, data)}{mark}")
        at += (4 + length + 7) & ~7
    return found


def main():
    log, before, after = sys.argv[1:]
    last, names, lines = None, {}, 0
    print("== Messages (p: the phone calls the field private)")
    for line in open(log, errors="replace"):
        stamp = line[6:18]
        if found := MESSAGE.search(line):
            way, number, name, turn, dump = found.groups()
            number = int(number, 16)
            if (number >> 8) & 0x3F not in GROUPS and name not in ALSO:
                names[name] = names.get(name, 0) + 1
                continue
            raw = bytes.fromhex(dump[: len(dump) // 2 * 2])
            body = raw[16:] if raw[:4] == bytes.fromhex("84195424") else raw
            slot = raw[8] if body is not raw else -1
            text = f"{'->' if way == 'SEND' else '<-'} {number:04x} {name} to {slot:02x} turn {turn}: {' '.join(fields(body))}"
        elif OTHER.search(line):
            text = "   " + private(line[18:].rstrip())[:260]
        else:
            continue
        if text == last:
            continue
        last, lines = text, lines + 1
        if lines <= 900:
            print(stamp, text)
    if lines > 900:
        print(f"... and {lines - 900} more")
    print("== Other messages, how often")
    print(", ".join(f"{name} {count}" for name, count in sorted(names.items())))
    print("== The network, what changed")
    old, new = ([private(line.rstrip()) for line in open(name, errors="replace")] for name in (before, after))
    for line in difflib.unified_diff(old, new, lineterm="", n=1):
        print(line[:220])


if __name__ == "__main__":
    main()
