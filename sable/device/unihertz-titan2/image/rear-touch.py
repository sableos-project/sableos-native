#!/usr/bin/python3 -I
"""Finds the touch chip of the back screen, on a phone that shows its test picture.

    ssh root@172.16.42.1 python3 -I - <rear-touch.py

Android's device tree has two: a CST92xx at 0x5a and a CST8xx at 0x15.
This says which one answers, with the screen on, and what it reports.
"""

import fcntl
import glob
import os
import struct
import subprocess
import time

RESET, IRQ, POWER = 31, 13, 81
# Each chip's address, and the register to ask with how many bytes to expect.
CHIPS = {0x5A: (b"\xd0\x00", 7), 0x15: (b"\x00", 7), 0x1A: (b"\xd0\x00", 7)}
FIXED = "/sys/bus/platform/drivers/reg-fixed-voltage"


def write(path, text):
    try:
        with open(path, "w", encoding="ascii") as file:
            file.write(text)
    except OSError as error:
        return error.strerror
    return "ok"


def lines(offsets, flags):
    """The pins as one request, of the phone's own GPIO controller."""
    for path in glob.glob("/dev/gpiochip*"):
        chip = os.open(path, os.O_RDWR | os.O_CLOEXEC)
        try:
            count = struct.unpack("32s32sI", fcntl.ioctl(chip, 0x8044B401, bytes(68)))[2]
            if count < 150:
                continue
            ask = struct.pack("64I32sQI20x240xII20xi", *offsets, *[0] * (64 - len(offsets)), b"rear-touch", flags, 0, len(offsets), 0, 0)
            return struct.unpack("588xi", fcntl.ioctl(chip, 0xC250B407, ask))[0]
        finally:
            os.close(chip)
    raise SystemExit("no GPIO controller")


def put(fd, bits):
    fcntl.ioctl(fd, 0xC010B40F, struct.pack("2Q", bits, 0b11))


def level(fd):
    return struct.unpack("2Q", fcntl.ioctl(fd, 0xC010B40E, struct.pack("2Q", 0, 1)))[0]


def ask(bus, address):
    register, size = CHIPS[address]
    try:
        fcntl.ioctl(bus, 0x0703, address)
        os.write(bus, register)
        return os.read(bus, size)
    except OSError:
        return None


def listen(bus, address, irq, seconds):
    end, last = time.monotonic() + seconds, None
    while time.monotonic() < end:
        report = ask(bus, address)
        now = (report and report.hex(" "), level(irq))
        if now != last:
            print(f"  0x{address:02x}: {now[0] or 'no answer'}, interrupt pin {now[1]}", flush=True)
            last = now
        time.sleep(0.02)


def look(bus, power):
    out = lines([POWER, RESET], 1 << 3)
    irq = lines([IRQ], 1 << 2)
    try:
        put(out, power)
        time.sleep(0.05)
        put(out, power | 2)
        start, found = time.monotonic(), {}
        while time.monotonic() - start < 1.5:
            for address in CHIPS:
                if address not in found and (report := ask(bus, address)) is not None:
                    found[address] = report
                    print(f"0x{address:02x} answers {time.monotonic() - start:.3f} s after the reset: {report.hex(' ')}", flush=True)
            time.sleep(0.005)
        if not found:
            print("No answer after the reset. Keep a finger moving on the back screen.", flush=True)
        for address in found or [0x15, 0x5A]:
            print("Touch the back screen now", flush=True)
            listen(bus, address, irq, 10)
        if 0x15 in found:
            fcntl.ioctl(bus, 0x0703, 0x15)
            for register in (0xA7, 0xA8, 0xA9, 0xAA):
                try:
                    os.write(bus, bytes([register]))
                    print(f"  0x15 register {register:02x}: {os.read(bus, 1).hex()}")
                except OSError as error:
                    print(f"  0x15 register {register:02x}: {error.strerror}")
        return bool(found)
    finally:
        os.close(irq)
        os.close(out)


def main():
    picture = subprocess.Popen(["/usr/libexec/sable/titan2-back-screen", "100"], stdout=subprocess.DEVNULL)
    regulator = None
    try:
        time.sleep(4)
        print("The driver, now that the screen is on:", write("/sys/bus/i2c/drivers/Hynitron-TS/bind", "2-005a"))
        if os.path.exists("/sys/bus/i2c/devices/2-005a/driver"):
            print("It found its chip. Nothing more to look for.")
            return
        for path in glob.glob(f"{FIXED}/*rear-touch*"):
            regulator = os.path.basename(path)
            print("Its power switch, freed:", write(f"{FIXED}/unbind", regulator))
        subprocess.run(["modprobe", "i2c-dev"], check=False)
        bus = os.open("/dev/i2c-2", os.O_RDWR | os.O_CLOEXEC)
        print("Power switch on")
        if not look(bus, 1):
            print("Power switch off")
            look(bus, 0)
        os.close(bus)
    finally:
        if regulator:
            write(f"{FIXED}/bind", regulator)
        picture.terminate()


if __name__ == "__main__":
    main()
