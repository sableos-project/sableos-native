#!/usr/bin/env python3
"""Fail closed on wrong PWM module identity, architecture, layout or provenance."""
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys

BASE = "8f26796aab3e06f6a2a329ea1b9f770064c1ea841b34cb54bb29823e93335617"
REFERENCE = "7240f363fd55f257c106473624869fab33b45e83f15e552169f1545657f15a70"
UPSTREAM = "96305a5515cf96d1d1b66adb014d8d3689f284bf"
SOURCE = "978b8b672d68e43b08c891132b974255489889aa"
VERMAGIC = "7.0.0-q25 SMP preempt mod_unload aarch64"

def require(ok, message):
    if not ok:
        raise ValueError(message)

def digest(data):
    return hashlib.sha256(data).hexdigest()

def elf(data):
    require(len(data) >= 64 and data[:6] == b"\x7fELF\x02\x01", "not ELF64 little-endian")
    header = struct.unpack_from("<16sHHIQQQIHHHHHH", data)
    require(header[1:3] == (1, 183), "not AArch64 relocatable ELF")
    offset, size, count, names = header[6], header[11], header[12], header[13]
    require(size == 64 and 0 < names < count and offset + count * size <= len(data), "invalid section table")
    sections = [struct.unpack_from("<IIQQQQIIQQ", data, offset + i * size) for i in range(count)]
    def payload(section):
        start, length = section[4:6]
        require(start + length <= len(data), "truncated section")
        return data[start:start + length]
    table = payload(sections[names])
    parsed = {}
    for section in sections:
        name = table[section[0]:].split(b"\0", 1)[0]
        # NOBITS has no file payload.
        if name in (b".modinfo", b".gnu.linkonce.this_module"):
            require(name not in parsed, "duplicate required ELF section")
            parsed[name] = payload(section)
    require(set(parsed) == {b".modinfo", b".gnu.linkonce.this_module"}, "missing module metadata")
    info = dict(v.split(b"=", 1) for v in parsed[b".modinfo"].split(b"\0") if b"=" in v)
    return len(parsed[b".gnu.linkonce.this_module"]), info

def check(module, compressed_reference):
    reference = compressed_reference.read_bytes()
    require(digest(reference) == REFERENCE, "not the pinned r98 sensor module")
    raw = subprocess.check_output(["zstd", "-q", "-dc", str(compressed_reference)])
    ref_size, ref_info = elf(raw)
    data = module.read_bytes()
    size, info = elf(data)
    require(ref_info.get(b"vermagic", b"").decode().strip() == VERMAGIC, "unexpected r98 vermagic")
    require(info.get(b"vermagic", b"").decode().strip() == VERMAGIC, "PWM vermagic differs")
    require(info.get(b"name") == b"sable_q25_backlight", "wrong module name")
    require(size == ref_size, f"struct module section size mismatch: PWM {size}, r98 {ref_size}")
    return {"base_sha256": BASE, "reference_sha256": REFERENCE, "upstream_commit": UPSTREAM,
            "kernel_commit": SOURCE, "module_sha256": digest(data), "this_module_size": size,
            "vermagic": VERMAGIC}

def main():
    mode, module, ref, receipt = sys.argv[1:5]
    module, ref, receipt = map(Path, (module, ref, receipt))
    actual = check(module, ref)
    if mode == "create":
        config, source = (Path(x) for x in sys.argv[5:7])
        actual["config_sha256"] = digest(config.read_bytes())
        actual["pwm_source_sha256"] = digest(source.read_bytes())
        receipt.write_text(json.dumps(actual, indent=2, sort_keys=True) + "\n")
    elif mode == "verify":
        recorded = json.loads(receipt.read_text())
        require(all(recorded.get(k) == v for k, v in actual.items()), "PWM module receipt mismatch")
    else:
        raise ValueError("unknown mode")
    print(f"PASS: r98 PWM module layout {actual['this_module_size']} bytes; vermagic and digest verified")

if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError, struct.error) as error:
        sys.exit(f"STOP: {error}")
