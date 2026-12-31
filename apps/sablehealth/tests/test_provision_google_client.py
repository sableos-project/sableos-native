# SPDX-License-Identifier: Apache-2.0
"""Synthetic credentials and injected SSH; never reads real client files or phones."""
import contextlib
import io
import json
import os
from pathlib import Path
import shlex
import stat
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from tools import provision_google_client as pc

RAW = b'{"installed":{"client_id":"synthetic.apps.googleusercontent.com","client_secret":"synthetic-not-for-logs"}}'


class ProvisionTest(unittest.TestCase):
    def test_schema_and_fixed_errors(self):
        pc.validate(RAW)
        pc.validate(b'{"installed":{"client_id":"synthetic.apps.googleusercontent.com"}}')
        for row in (b'', b'x' * 16385, b'not-json', b'\xff', b'['*1200+b']'*1200, b'[]', b'{"web":{}}',
                    b'{"installed":{}}', b'{"installed":{"client_id":1}}',
                    b'{"installed":{"client_id":"wrong"}}',
                    json.dumps({'installed': {'client_id': 'x'*513+'.apps.googleusercontent.com'}}).encode(),
                    json.dumps({'installed': {'client_id': 'synthetic.apps.googleusercontent.com','client_secret': 1}}).encode(),
                    json.dumps({'installed': {'client_id': 'synthetic.apps.googleusercontent.com','client_secret': 'x'*513}}).encode()):
            with self.subTest(size=len(row)):
                with self.assertRaises(pc.Hold):pc.validate(row)
        with self.assertRaisesRegex(pc.Hold,'DIGEST_FORMAT'):pc.remote_script('bad')
        for target in ('-oProxyCommand=bad','root@bad name','user@phone','root@phone\n'):
            with self.assertRaisesRegex(pc.Hold,'TARGET_FORMAT'):pc.command(target,'a'*64)

    def test_only_pipe_contains_client_and_no_host_write(self):
        with patch.object(pc.subprocess,'run') as run:
            result=pc.stage(RAW,'root@172.16.42.1')
            self.assertEqual(result['disposition'],'PASS_CLIENT_SHAPE_NOT_STAGED')
            run.assert_not_called()
        with patch.object(pc.subprocess,'run',return_value=SimpleNamespace(returncode=0,stdout=b'/home/user/Documents/SableHealth/google-health-desktop.json\n')) as run:
            result=pc.stage(RAW,'root@172.16.42.1',True)
            self.assertFalse(result['authorization_started'])
            args=run.call_args.args[0]
            self.assertNotIn('synthetic-not-for-logs',' '.join(args))
            self.assertEqual(run.call_args.kwargs['input'],RAW)
            self.assertIn('StrictHostKeyChecking=yes',args)
            self.assertIn('BatchMode=yes',args)
            self.assertEqual(shlex.split(args[-1])[:4],['su','-s','/bin/sh','-c'])
            self.assertEqual(shlex.split(args[-1])[-1],'user')

    def test_transfer_errors_do_not_disclose_provider_data(self):
        for response,message in ((SimpleNamespace(returncode=2,stdout=RAW),'SSH_OR_PRIVATE_STAGE_FAILED'),
                                 (SimpleNamespace(returncode=0,stdout=b'private\n/home/user/Documents/SableHealth/google-health-desktop.json'),'STAGE_RECEIPT_FORMAT'),
                                 (SimpleNamespace(returncode=0,stdout=b'relative/Documents/SableHealth/google-health-desktop.json'),'STAGE_RECEIPT_FORMAT'),
                                 (SimpleNamespace(returncode=0,stdout=b'/other/file'),'STAGE_RECEIPT_FORMAT'),
                                 (SimpleNamespace(returncode=0,stdout=b'/'+b'x'*4096),'STAGE_RECEIPT_FORMAT'),
                                 (SimpleNamespace(returncode=0,stdout=b'/private\x1b/Documents/SableHealth/google-health-desktop.json'),'STAGE_RECEIPT_FORMAT')):
            with patch.object(pc.subprocess,'run',return_value=response):
                with self.assertRaisesRegex(pc.Hold,message):pc.stage(RAW,'root@phone',True)

    def test_real_private_script_transfer_and_no_overwrite(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);folder=root/'private';binary=root/'bin';binary.mkdir()
            identity=binary/'id';identity.write_text('#!/bin/sh\necho 1000\n');identity.chmod(0o700)
            import hashlib
            script=pc.remote_script(hashlib.sha256(RAW).hexdigest())
            script=script.replace('folder="$HOME/Documents/SableHealth"','folder='+shlex.quote(str(folder)))
            env=os.environ|{'PATH':str(binary)+os.pathsep+os.environ['PATH']}
            def run(data):return subprocess.run(['/bin/sh','-c',script],input=data,capture_output=True,env=env,timeout=5)
            for _ in range(2):self.assertEqual(run(RAW).returncode,0)
            target=folder/'google-health-desktop.json'
            self.assertEqual(target.read_bytes(),RAW)
            self.assertEqual(stat.S_IMODE(target.stat().st_mode),0o600)
            self.assertEqual(stat.S_IMODE(folder.stat().st_mode),0o700)
            self.assertNotEqual(run(RAW+b'changed').returncode,0)
            target.write_bytes(b'older-owner-client')
            self.assertNotEqual(run(RAW).returncode,0)
            self.assertEqual(target.read_bytes(),b'older-owner-client')
            target.unlink();other=root/'owner-file';other.write_bytes(b'preserve')
            target.symlink_to(other)
            self.assertNotEqual(run(RAW).returncode,0)
            self.assertEqual(other.read_bytes(),b'preserve')
            self.assertEqual(list(folder.glob('.client.*')),[])

    def test_cli_redacts_errors_and_tty_guard(self):
        stream=SimpleNamespace(buffer=io.BytesIO(RAW),isatty=lambda:False)
        with patch('sys.argv',['tool']),patch.object(pc.sys,'stdin',stream),contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(pc.main(),0)
            self.assertNotIn('synthetic-not-for-logs',out.getvalue())
        for error in (pc.Hold('CLIENT_FORMAT'),OSError('synthetic-not-for-logs'),ValueError('synthetic-not-for-logs'),subprocess.TimeoutExpired('synthetic-not-for-logs',1)):
            with patch('sys.argv',['tool']),patch.object(pc.sys,'stdin',SimpleNamespace(buffer=io.BytesIO(RAW),isatty=lambda:False)),patch.object(pc,'stage',side_effect=error),contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(pc.main(),2)
                self.assertNotIn('synthetic-not-for-logs',out.getvalue())
        with patch('sys.argv',['tool']),patch.object(pc.sys,'stdin',SimpleNamespace(isatty=lambda:True)),contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(pc.main(),2)
            self.assertIn('PIPE_CLIENT_JSON_ON_STDIN',out.getvalue())


if __name__=='__main__':unittest.main()
