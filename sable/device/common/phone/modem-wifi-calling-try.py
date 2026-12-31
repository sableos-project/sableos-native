"""Runs on the phone as root, sent over ssh: tells the modem of the Wi-Fi.

    ssh <phone> python3 -I - <sable/device/common/phone/modem-wifi-calling-try.py

For MediaTek's modems that do Wi-Fi calling themselves, as the Titan 2's (see
modem-wifi-calling.py). How the commands are written is a guess in part, so
each goes in a few forms until the modem takes one. Then it listens for a
minute, and takes everything back. ModemManager holds the modem's port, so it
stops for that: no service for about two minutes. Names of networks, addresses
and long numbers are left out.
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

DONE = re.compile(r"(?:^|\n)(OK|ERROR|\+CM[ES] ERROR:[^\r\n]*)\r?\n")
hidden = []  # what of the Wi-Fi must not be printed


def private(text):
    for word in sorted(filter(None, hidden), key=len, reverse=True):
        text = text.replace(word, "<wifi>")
    text = re.sub(r"\b\d{1,3}(?:\.\d{1,3}){3}\b", "<ip>", text)
    text = re.sub(r"(?i)\b(?:[0-9a-f]{0,4}:){3,}[0-9a-f]{0,4}", "<address>", text)
    return re.sub(r"[+]?\b\d{7,}\b", "<number>", text)


class Modem:
    def __init__(self, name):
        self.port = os.open(name, os.O_RDWR | os.O_NOCTTY | os.O_CLOEXEC)
        try:
            tty.setraw(self.port)
        except termios.error:
            pass
        self.start = time.monotonic()

    def heard(self, text, but=""):
        for line in filter(None, (line.strip() for line in text.splitlines())):
            if line not in ("OK", but):
                print(f"    {time.monotonic() - self.start:5.1f} s  {private(line)[:220]}", flush=True)

    def read(self, wait):
        return os.read(self.port, 4096).decode(errors="replace") if select.select([self.port], [], [], wait)[0] else ""

    def listen(self, seconds):
        until, text = time.monotonic() + seconds, ""
        while time.monotonic() < until:
            text += self.read(0.3)
            whole, mark, rest = text.rpartition("\n")
            if mark:
                self.heard(whole)
                text = rest
        self.heard(text)

    def ask(self, command, patience=8, quiet=False):
        self.listen(0)
        os.write(self.port, command.encode() + b"\r")
        text, until = "", time.monotonic() + patience
        while time.monotonic() < until and not DONE.search(text):
            text += self.read(0.2)
        end = DONE.search(text)
        if not quiet:
            self.heard(text[: end.start()] if end else text, command)
        return end[1] if end else "no answer"

    def tell(self, name, *forms):
        """The first of these forms that the modem takes."""
        for number, form in enumerate(forms, 1):
            answer = self.ask(f"AT+{name}={form}")
            print(f"  {name}, form {number}: {answer}", flush=True)
            if answer == "OK":
                return True
        return False


def run(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout


def wifi():
    """The Wi-Fi's network, access point, addresses, gateways and name servers."""
    device = next((os.path.basename(os.path.dirname(p)) for p in glob.glob("/sys/class/net/*/phy80211")), "wlan0")
    network = access = ""
    for line in run("nmcli", "-e", "no", "-t", "-f", "IN-USE,BSSID,SSID", "dev", "wifi", "list", "--rescan", "no").splitlines():
        if found := re.match(r"\*:((?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}):(.*)", line):
            access, network = found[1].lower(), found[2]
    shown = {}
    for line in run("nmcli", "-e", "no", "-t", "-f", "IP4,IP6", "dev", "show", device).splitlines():
        key, _, value = line.partition(":")
        shown.setdefault(re.sub(r"\[\d+\]", "", key), []).append(value)
    with open(f"/sys/class/net/{device}/address") as f:
        own = f.read().strip()
    with open(f"/sys/class/net/{device}/mtu") as f:
        mtu = int(f.read())
    four = next(iter(shown.get("IP4.ADDRESS", [])), "")
    six = next((a for a in shown.get("IP6.ADDRESS", []) if a[:4].lower() not in ("fe80",) and a[:2].lower() not in ("fd", "fc")), "")
    gates = [next((g for g in shown.get(k, []) if g not in ("", "--")), "") for k in ("IP4.GATEWAY", "IP6.GATEWAY")]
    names = shown.get("IP4.DNS", []) + shown.get("IP6.DNS", [])
    hidden.extend([network, access, own, *four.split("/")[:1], *six.split("/")[:1], *gates, *names])
    return device, network, access, own, mtu, four, six, gates, names


def talk(modem, of):
    device, network, access, own, mtu, four, six, gates, names = of
    print("== Before", flush=True)
    modem.ask("ATE0", quiet=True)
    modem.ask("AT+CMEE=1", quiet=True)
    for command in ("AT+CIREG=2", "AT+CIREG?", "AT+EWFCP?", "AT+EWFCP=?", "AT+EEPDG?", "AT+EIWLPLEN?", "AT+EIMSCFG?"):
        print(f"  {command}: {modem.ask(command)}", flush=True)
    address, _, prefix = four.partition("/")
    address6, _, prefix6 = six.partition("/")
    servers = ",".join(f'"{n}"' for n in names[:4])
    count = len(names[:4])
    print("== Telling the modem", flush=True)
    try:
        modem.tell("EIMSCFG", "1,0,1,0,1,1")
        modem.tell("EWIFIEN", f'"{device}",1', f'"{device}",1,0', "1")
        modem.tell(
            "EWIFIASC",
            f'"{device}",1,"{network}","{access}",{mtu},"{own}"',
            f'"{device}",1,"{network}","{access}",{mtu}',
            f'"{device}",1,"{network}","{access}"',
            f'"{device}",1,"{access}","{network}"',
            f'"{device}","{own}",1,"{network}","{access}"',
            f'1,"{network}","{access}"',
        )
        modem.tell("EWIFISIGLVL", f'"{device}",-50,40', "-50,40")
        modem.tell(
            "EWIFIADDR",
            f'"{device}","{address}","{address6}",{prefix or 0},{prefix6 or 0},"{gates[0]}","{gates[1]}",{count},{servers}',
            f'"{device}","{own}",{prefix or 0},{prefix6 or 0},"{address}","{address6}","{gates[0]}","{gates[1]}",{count},{servers}',
            f'"{device}","{address}","{address6}",{prefix or 0},{prefix6 or 0},"{gates[0]}","{gates[1]}"',
            f'"{device}","{address}","{address6}"',
        )
        print("== Listening", flush=True)
        modem.listen(25)
        print("  Wi-Fi first:", flush=True)
        modem.tell("EWFCP", "2")
        modem.listen(35)
        for command in ("AT+CIREG?", "AT+EWFCP?"):
            print(f"  {command}: {modem.ask(command)}", flush=True)
    finally:
        print("== Taking it back", flush=True)
        modem.tell("EWFCP", "1")
        modem.tell("EWIFIASC", f'"{device}",0,"","",0,""', f'"{device}",0,"",""', f'"{device}",0')
        modem.tell("EWIFIEN", f'"{device}",0', f'"{device}",0,0', "0")
        modem.tell("EIMSCFG", "1,0,0,0,1,1")


def main():
    ports = sorted(glob.glob("/dev/wwan0at0") or glob.glob("/dev/wwan0at*"))
    if not ports:
        raise SystemExit("no AT port here")
    of = wifi()
    print(f"== The Wi-Fi: {'on' if of[2] else 'NOT FOUND'}, IPv4 {'yes' if of[5] else 'no'}, IPv6 {'yes' if of[6] else 'no'}", flush=True)
    if not of[2] or not of[5]:
        raise SystemExit("Connect to a Wi-Fi first.")
    for number in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(number, lambda *_: exit(1))
    subprocess.run(["systemctl", "stop", "ModemManager"], check=True)
    try:
        talk(Modem(ports[0]), of)
    finally:
        subprocess.run(["systemctl", "start", "ModemManager"], check=True)
    print("== done")


if __name__ == "__main__":
    main()
