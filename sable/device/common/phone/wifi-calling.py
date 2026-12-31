"""Runs on the phone as root, sent over ssh: whether Wi-Fi calling is possible.

    ssh <phone> python3 -I - <sable/device/common/phone/wifi-calling.py

1. Whether the modem lets a program ask the SIM to sign in to the carrier
   (AUTHENTICATE of 3GPP TS 31.102, with a made-up challenge that the SIM must
   turn down). ModemManager holds the modem's port, so it stops for that: there
   are no calls, texts or mobile data for up to a minute.
2. Whether the carrier's server for Wi-Fi calling answers (the first message of
   IKEv2, RFC 7296), over the network the phone uses now.

It changes no setting, and says neither the SIM's number nor an address.
"""

import glob
import os
import re
import select
import signal
import socket
import struct
import subprocess
import termios
import time
import tty

USIM, ISIM = "A0000000871002", "A0000000871004"
# The 2048-bit group of RFC 3526, IKE's group 14.
PRIME = int(
    "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD"
    "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"
    "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F"
    "83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B"
    "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510"
    "15728E5A8AACAA68FFFFFFFFFFFFFFFF",
    16,
)


def ask(port, command, seconds=5):
    """The modem's answer to an AT command, its final line included."""
    while select.select([port], [], [], 0)[0]:
        os.read(port, 4096)
    os.write(port, command.encode() + b"\r")
    answer, end = b"", time.monotonic() + seconds
    while (left := end - time.monotonic()) > 0 and select.select([port], [], [], left)[0]:
        answer += os.read(port, 4096)
        if re.search(rb"(^|\r\n)(OK|ERROR|\+CM[ES] ERROR: [^\r]*)\r\n", answer):
            break
    return answer.decode(errors="replace")


def said(answer):
    return " ".join(answer.split()[-4:]) or "no answer"


def challenge(channel):
    """AUTHENTICATE with a challenge that is nobody's."""
    kind = channel if channel < 4 else 0x40 | channel - 4
    return f"{kind:02X}88008122" + ("10" + os.urandom(16).hex() + "10" + os.urandom(16).hex()).upper() + "00"


def verdict(status):
    # 9862: the challenge is not the carrier's. That is the right answer.
    return "OK, it answers sign-ins" if status == "9862" else f"answered {status}"


def applications(port):
    """The applications on the SIM, by its own list (EF_DIR)."""
    found = re.findall(r"4F([0-9A-F]{2})((?:[0-9A-F]{2})+)", ask(port, "AT+CUAD", 10).upper())
    if not found:
        for record in range(1, 7):
            answer = ask(port, f"AT+CRSM=178,12030,{record},4,0", 10).upper()
            if not (data := re.search(r"\+CRSM: 144,\d+,\"?([0-9A-F]+)", answer)):
                if record == 1:
                    print(f"  its list of applications: {said(answer)}")
                break
            found += re.findall(r"^61..4F([0-9A-F]{2})((?:[0-9A-F]{2})+)", data[1])
    return [rest[: 2 * int(length, 16)] for length, rest in found]


def by_channel(port, application):
    """By the commands for a channel of one's own (AT+CCHO, AT+CGLA)."""
    for name in (f'"{application}"', application):
        opened = ask(port, f"AT+CCHO={name}", 10)
        if found := re.search(r"\+CCHO: (\d+)|^\s*(\d+)\s*$", opened, re.M):
            break
    else:
        return f"no channel: {said(opened)}"
    channel = int(found[1] or found[2])
    try:
        command = challenge(channel)
        reply = ask(port, f'AT+CGLA={channel},{len(command)},"{command}"', 10)
        status = re.search(r'\+CGLA: \d+,"?[0-9A-Fa-f]*?([0-9A-Fa-f]{4})"?\s', reply)
        return verdict(status[1].upper()) if status else said(reply)
    finally:
        ask(port, f"AT+CCHC={channel}")


def plain(port, command):
    """The SIM's answer to a command of its own (AT+CSIM), and its status."""
    reply = ask(port, f'AT+CSIM={len(command)},"{command}"', 10)
    found = re.search(r'\+CSIM: \d+,"?([0-9A-Fa-f]*?)([0-9A-Fa-f]{4})"?\s', reply)
    return (found[1].upper(), found[2].upper()) if found else ("", said(reply))


def by_command(port, application):
    """By plain commands to the SIM, on a channel they open."""
    data, status = plain(port, "0070000001")
    if status != "9000" or not data:
        return f"no channel: {status}"
    channel = int(data, 16)
    kind = channel if channel < 4 else 0x40 | channel - 4
    try:
        _, status = plain(port, f"{kind:02X}A4040C{len(application) // 2:02X}{application}")
        return verdict(plain(port, challenge(channel))[1]) if status == "9000" else f"not chosen: {status}"
    finally:
        plain(port, f"007080{channel:02X}")


def home(port):
    """The carrier's country and network code, from the SIM's number."""
    number = re.search(r"^\s*(\d{14,15})\s*$", ask(port, "AT+CIMI"), re.M)
    if not number:
        return None
    # Three digits of network in North America, two in most other places.
    code = number[1][:6] if 302 <= int(number[1][:3]) <= 316 else number[1][:5]
    return code[:3], code[3:].zfill(3)


def sim():
    ports = sorted(glob.glob("/dev/wwan0at0") or glob.glob("/dev/wwan0at*"))
    if not ports:
        print("  no AT port here")
        return None
    subprocess.run(["systemctl", "stop", "ModemManager"], check=True)
    try:
        port = os.open(ports[0], os.O_RDWR | os.O_NOCTTY | os.O_CLOEXEC)
        try:
            try:
                tty.setraw(port)
            except termios.error:
                pass
            ask(port, "ATE0")
            for command in ("+CCHO", "+CGLA", "+CSIM", "+CUAD", "+ESIMAUTH", "+EAUTH"):
                print(f"  AT{command}=?: {said(ask(port, f'AT{command}=?'))}")
            there = applications(port)
            for name, start in (("SIM", USIM), ("SIM for calls over the internet", ISIM)):
                application = next((a for a in there if a.startswith(start)), None)
                print(f"  {name}: {'on its list' if application else 'not on its list'}")
                print(f"    by a channel: {by_channel(port, application or start)}")
                print(f"    by commands: {by_command(port, application or start)}")
            print(f"  without a channel: {verdict(plain(port, challenge(0))[1])}")
            return home(port)
        finally:
            os.close(port)
    finally:
        subprocess.run(["systemctl", "start", "ModemManager"], check=True)


def hello():
    """IKE_SA_INIT: AES with SHA-256 or SHA-1, and group 14."""

    def transform(kind, number, bits=0, last=False):
        extra = struct.pack(">HH", 0x800E, bits) if bits else b""
        return struct.pack(">BBHBBH", 0 if last else 3, 0, 8 + len(extra), kind, 0, number) + extra

    transforms = [
        transform(1, 12, 256),
        transform(1, 12, 128),
        transform(2, 5),
        transform(2, 2),
        transform(3, 12),
        transform(3, 2),
        transform(4, 14, last=True),
    ]
    offer = b"".join(transforms)
    offer = struct.pack(">BBHBBBB", 0, 0, 8 + len(offer), 1, 1, 0, len(transforms)) + offer
    public = pow(2, int.from_bytes(os.urandom(32), "big"), PRIME).to_bytes(256, "big")
    parts = [(33, offer), (34, struct.pack(">HH", 14, 0) + public), (40, os.urandom(32))]
    body = b""
    for i, (_, data) in enumerate(parts):
        following = parts[i + 1][0] if i + 1 < len(parts) else 0
        body += struct.pack(">BBH", following, 0, 4 + len(data)) + data
    mine = os.urandom(8)
    return mine, mine + bytes(8) + struct.pack(">BBBBII", parts[0][0], 0x20, 34, 8, 0, 28 + len(body)) + body


def told(answer):
    """What the server says: it agrees, or its reason."""
    kind, at = answer[16], 28
    while kind and at + 4 <= len(answer):
        following, _, length = struct.unpack(">BBH", answer[at : at + 4])
        if kind == 33:
            return "it agrees to a tunnel"
        if kind == 41:
            return f"it answers with notice {struct.unpack('>H', answer[at + 6 : at + 8])[0]}"
        kind, at = following, at + max(length, 4)
    return "it answers"


def server(country, network):
    name = f"epdg.epc.mnc{network}.mcc{country}.pub.3gppnetwork.org"
    print(f"  {name}")
    try:
        found = socket.getaddrinfo(name, 500, type=socket.SOCK_DGRAM)
    except OSError as e:
        print(f"  FAILED: it has no address: {e}")
        return
    for family, kind, _, _, address in found[:4]:
        mine, message = hello()
        version = "IPv6" if family == socket.AF_INET6 else "IPv4"
        with socket.socket(family, kind) as s:
            s.settimeout(3)
            try:
                s.connect(address)
                for _ in range(2):
                    s.send(message)
                    try:
                        answer = s.recv(4096)
                    except TimeoutError:
                        continue
                    if len(answer) >= 28 and answer[:8] == mine:
                        print(f"  OK over {version}: {told(answer)}")
                        return
                print(f"  {version}: no answer")
            except OSError as e:
                print(f"  {version}: {e.strerror}")
    print("  FAILED: the server does not answer")


def main():
    # ModemManager comes back whatever ends this.
    for number in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(number, lambda *_: exit(1))
    print("== The SIM (no service for up to a minute)", flush=True)
    carrier = sim()
    print("== The carrier's server for Wi-Fi calling", flush=True)
    if carrier:
        server(*carrier)
    else:
        print("  not asked: the SIM does not say whose it is")
    print("== done")


if __name__ == "__main__":
    main()
