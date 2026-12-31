"""Runs on the phone as root, sent over ssh: whether the modem knows Wi-Fi calling.

    ssh <phone> python3 -I - <sable/device/common/phone/modem-wifi-calling.py

MediaTek's modems can hold the tunnel to the carrier themselves, when the
phone tells them of its Wi-Fi. This asks which of those commands the modem has
(AT+X=?) and how some stand (AT+X?), and sets nothing. ModemManager holds the
modem's port, so it stops for that: no service for up to a minute. Long
numbers are left out.
"""

import glob
import os
import re
import select
import signal
import subprocess
import termios
import time
import tty

NAMES = """EWIFIEN EWIFIASC EWIFIIP EWFIIP EWIFIIPADDR EWIFISIGLVL EWIFISIG EWFCCFG EWFCPREF EWFCMODE EWFCST EWFCAID
EWFC EIWLPL EIWLPREF EIWLCFG EIWLSTATE EIWLPDN EIWLPDNHO EIWLPING EIWLEN EIWLAN EEPDG EPDG ENATTKEEPALIVE ENATT
EIMSGEO EIMSCFG EIMSWFC EIMSVOWIFI EIMSVOLTE EIMSVOICE EIMSPDN EIMSRCS EIMS CIREG CAVIMS CEVDP CMMIVT EVDP EPSVO
ERPRAT ERAT EGTYPE EIF EIPSPI EWLANSTA ECFGGET ECFGSET EHOSTCFG""".split()
STANDING = "EIMSCFG EIMSVOWIFI EIMSWFC EWFCCFG EWFCPREF EWIFIEN EWIFIASC EIWLPL EIWLSTATE EIWLAN CIREG ERAT EPDG EWFC".split()


def ask(port, command, patience=4):
    while select.select([port], [], [], 0)[0]:
        os.read(port, 4096)
    os.write(port, command.encode() + b"\r")
    answer, until = b"", time.monotonic() + patience
    while time.monotonic() < until:
        if select.select([port], [], [], 0.2)[0]:
            answer += os.read(port, 4096)
            if re.search(rb"(?:^|\n)(?:OK|ERROR|\+CM[ES] ERROR:[^\r]*)\r?\n", answer):
                break
    text = " ".join(answer.decode(errors="replace").replace(command, "").split())
    return re.sub(r"\d[\d.:-]{6,}\d", "<number>", text)[:200] or "no answer"


def main():
    ports = sorted(glob.glob("/dev/wwan0at0") or glob.glob("/dev/wwan0at*"))
    if not ports:
        raise SystemExit("no AT port here")
    for number in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(number, lambda *_: exit(1))
    print("== The modem (no service for up to a minute)", flush=True)
    subprocess.run(["systemctl", "stop", "ModemManager"], check=True)
    try:
        port = os.open(ports[0], os.O_RDWR | os.O_NOCTTY | os.O_CLOEXEC)
        try:
            tty.setraw(port)
        except termios.error:
            pass
        ask(port, "ATE0")
        ask(port, "AT+CMEE=1")
        print(f"  a command that nobody has: {ask(port, 'AT+ENOSUCHTHING=?')}")
        for name in NAMES:
            print(f"  {name}=?: {ask(port, f'AT+{name}=?')}")
        for name in STANDING:
            print(f"  {name}?: {ask(port, f'AT+{name}?')}")
        os.close(port)
    finally:
        subprocess.run(["systemctl", "start", "ModemManager"], check=True)
    print("== The network interfaces")
    print(" ", " ".join(sorted(os.listdir("/sys/class/net"))))
    print("== done")


if __name__ == "__main__":
    main()
