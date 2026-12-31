#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Owner-only stdin credential staging; no credentials in argv, files on the host, or logs."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import shlex
import subprocess
import sys

LIMIT = 16_384
DESTINATION = 'Documents/SableHealth/google-health-desktop.json'


class Hold(Exception):
    """Allowlisted diagnostic only."""


def validate(raw):
    if not 0 < len(raw) <= LIMIT:
        raise Hold('CLIENT_SIZE')
    try:
        row = json.loads(raw)
    except (ValueError, UnicodeError, RecursionError):
        raise Hold('CLIENT_JSON') from None
    installed = row.get('installed') if isinstance(row, dict) else None
    if not isinstance(installed, dict):
        raise Hold('DESKTOP_INSTALLED_CLIENT_REQUIRED')
    client = installed.get('client_id')
    secret = installed.get('client_secret', '')
    if (not isinstance(client, str) or not client.endswith('.apps.googleusercontent.com')
            or len(client) > 512 or not isinstance(secret, str) or len(secret) > 512):
        raise Hold('CLIENT_FORMAT')


def remote_script(digest):
    if not re.fullmatch('[0-9a-f]{64}', digest):
        raise Hold('DIGEST_FORMAT')
    return '''set -eu
umask 077
test "$(id -u)" = 1000
folder="$HOME/Documents/SableHealth"
mkdir -p "$folder"
chmod 700 "$folder"
target="$folder/google-health-desktop.json"
test ! -L "$target" || { echo CLIENT_SYMLINK >&2; exit 3; }
temporary=$(mktemp "$folder/.client.XXXXXX")
trap 'rm -f "$temporary"' EXIT
cat >"$temporary"
actual=$(sha256sum "$temporary")
actual=${actual%% *}
test "$actual" = ''' + digest + ''' || { echo TRANSFER_DRIFT >&2; exit 3; }
if test -e "$target"; then
    cmp -s "$temporary" "$target" || { echo EXISTING_CLIENT_DIFFERS >&2; exit 3; }
else
    ln "$temporary" "$target"
fi
chmod 600 "$target"
printf '%s\\n' "$target"
'''


def command(target, digest):
    if not re.fullmatch(r'root@[A-Za-z0-9][A-Za-z0-9.:-]{0,252}', target):
        raise Hold('TARGET_FORMAT')
    remote = shlex.join(['su', '-s', '/bin/sh', '-c', remote_script(digest), 'user'])
    return ['ssh', '-T', '-o', 'BatchMode=yes',
            '-o', 'UserKnownHostsFile=' + str(Path.home() / '.ssh/known_hosts_titan2'),
            '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=10', target, remote]


def stage(raw, target, execute=False):
    validate(raw)
    arguments = command(target, hashlib.sha256(raw).hexdigest())
    if not execute:
        return {'disposition': 'PASS_CLIENT_SHAPE_NOT_STAGED', 'authorization_started': False}
    result = subprocess.run(arguments, input=raw, capture_output=True, timeout=30, check=False)
    if result.returncode:
        raise Hold('SSH_OR_PRIVATE_STAGE_FAILED_NO_FILE_OVERWRITE')
    path = result.stdout.decode('utf-8').strip()
    if (not path.startswith('/') or len(path) > 4096
            or any(c in path for c in ('\n', '\r', '\x1b'))
            or not path.endswith('/' + DESTINATION)
            or PurePosixPath(path).name != 'google-health-desktop.json'):
        raise Hold('STAGE_RECEIPT_FORMAT')
    return {'disposition': 'PASS_CLIENT_STAGED_NOT_AUTHORIZED', 'device_path': path,
            'authorization_started': False, 'health_data_read': False}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--target', default='root@172.16.42.1')
    parser.add_argument('--stage', action='store_true', help='Copy privately; default validates stdin only.')
    args = parser.parse_args()
    try:
        if sys.stdin.isatty():
            raise Hold('PIPE_CLIENT_JSON_ON_STDIN')
        raw = sys.stdin.buffer.read(LIMIT + 1)
        print(json.dumps(stage(raw, args.target, args.stage), indent=2))
        return 0
    except (Hold, OSError, ValueError, subprocess.TimeoutExpired) as error:
        print('HOLD_GOOGLE_CLIENT:', str(error) if isinstance(error, Hold) else 'LOCAL_TRANSFER_ERROR')
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
