#!/bin/sh
# Runs on the phone, sent over ssh: what picture messages depend on, and what
# the log says of them. Long numbers and addresses are left out. It changes no
# setting; asking the MMS service has it start if it does not run.
#
#   ssh <phone> sh -s <sable/device/common/phone/mms.sh
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
B="busctl --user"
[ "$(id -u)" = 0 ] && B="busctl --user --machine=user@"
{
grep SABLE_COMMIT /etc/os-release
for f in /home/*/.local/state/marathon/sims /home/*/.local/state/marathon/mms-*; do echo "== $f"; cat "$f"; done
echo "== mmsd"
pgrep -af mmsd
$B call org.ofono.mms /org/ofono/mms org.ofono.mms.Manager GetServices
$B call org.ofono.mms /org/ofono/mms org.ofono.mms.ModemManager ViewSettings
echo "== modems"
mmcli -L
for m in $(mmcli -L | sed -n "s|.*Modem/\([0-9]*\).*|\1|p"); do
mmcli -m "$m" | grep -iE "state|slot|sim|bearer|operator|registration|device:"
for b in $(mmcli -m "$m" | grep -o "Bearer/[0-9]*" | sort -u | cut -d/ -f2); do mmcli -b "$b" | grep -iE "connected|apn|interface|error"; done
done
echo "== carrier"
# Any HTTP answer will do: the carrier is there on that connection. Asked as
# marathon-telephonyd does (mmsc.rs), by the connection's own name servers.
python3 -I - "$(head -n 1 /home/*/.local/state/marathon/mms-automatic)" <<"EOF"
import re, socket, struct, subprocess, sys
from urllib.parse import urlsplit

def run(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout

def bound(family, kind, interface):
    s = socket.socket(family, kind)
    s.settimeout(6)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, interface.encode())
    return s

def family(address):
    return socket.AF_INET6 if ":" in address else socket.AF_INET

def ask(interface, server, host, kind):
    name = b"".join(bytes([len(p)]) + p.encode() for p in host.split(".")) + b"\0"
    with bound(family(server), socket.SOCK_DGRAM, interface) as s:
        s.connect((server, 53))
        s.send(struct.pack(">6H", 7, 256, 1, 0, 0, 0) + name + struct.pack(">2H", kind, 1))
        answer = s.recv(4096)
    at, found = 12 + len(name) + 4, []
    for _ in range(struct.unpack(">H", answer[6:8])[0]):
        while answer[at] and answer[at] < 192:
            at += answer[at] + 1
        at += 2 if answer[at] else 1
        what, _, _, length = struct.unpack(">2HIH", answer[at:at + 10])
        data = answer[at + 10:at + 10 + length]
        at += 10 + length
        if what == kind:
            found.append(socket.inet_ntop(socket.AF_INET if kind == 1 else socket.AF_INET6, data))
    return found

url = urlsplit(sys.argv[1])
bearers = set()
for modem in re.findall(r"Modem/(\d+)", run("mmcli", "-L")):
    bearers |= set(re.findall(r"bearers\S*\s*:\s*\S*/Bearer/(\d+)", run("mmcli", "-m", modem, "-K")))
for bearer in sorted(bearers):
    of = run("mmcli", "-b", bearer, "-K")
    interface = re.search(r"status\.interface\s*:\s*(\S+)", of)
    if not re.search(r"status\.connected\s*:\s*yes", of) or not interface or interface[1] == "--":
        continue
    interface = interface[1]
    servers = [a for a in re.findall(r"dns\S*\s*:\s*(\S+)", of) if a[0].isalnum() and ("." in a or ":" in a)]
    kinds = [k for k, v in ((1, 4), (28, 6)) if re.search(rf"ipv{v}-config\.address\s*:\s*[0-9a-f]", of)]
    print(f"{interface}: {len(servers)} name servers, IPv{chr(43).join({1: chr(52), 28: chr(54)}[k] for k in kinds) or chr(63)}")
    addresses = []
    for server in servers:
        for kind in kinds:
            try:
                addresses += ask(interface, server, url.hostname, kind)
            except (OSError, struct.error, IndexError) as e:
                print(f"  name server over IPv{4 if family(server) == socket.AF_INET else 6}: {e}")
        if addresses:
            break
    if not addresses:
        print("  FAILED: the carrier's MMS server has no address there")
    for address in addresses:
        try:
            with bound(family(address), socket.SOCK_STREAM, interface) as s:
                s.connect((address, url.port or 80))
                s.send(f"GET {url.path} HTTP/1.1\r\nHost: {url.netloc}\r\nConnection: close\r\n\r\n".encode())
                line = s.recv(200).split(b"\r\n")[0].decode(errors="replace")
            print("  OK:" if line.startswith("HTTP") else "  FAILED:", line or "no answer")
            break
        except OSError as e:
            print(f"  FAILED: IPv{4 if family(address) == socket.AF_INET else 6}: {e}")
print("== checked")
EOF
echo "== log"
journalctl -b --no-pager -o short | grep -iE "mmsd|mms-bearer|telephonyd|\[mms\]" | grep -v "sudo" | tail -80
} 2>&1 | sed -E "s/[0-9]{7,}/<number>/g; s/([0-9a-f]{1,4}:){3,}[0-9a-f:]*/<ip>/g; s/([0-9]{1,3}\.){3}[0-9]{1,3}/<ip>/g" | cut -c1-300
