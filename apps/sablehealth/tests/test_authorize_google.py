"""Synthetic loopback and OAuth boundary tests; no network to Google."""
import contextlib
import io
import json
import pathlib
import tempfile
import threading
import unittest
import urllib.parse
import urllib.request
from unittest.mock import Mock, patch

from tools import authorize_google as auth


class AuthorizationTest(unittest.TestCase):
    def test_url_and_callback(self):
        url = auth.auth_url("client", "http://127.0.0.1:1/", "state", "verifier")
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query)
        self.assertEqual(query["code_challenge_method"], ["S256"])
        self.assertEqual(set(query["scope"][0].split()), auth.SCOPES)
        self.assertEqual(query["access_type"], ["online"])
        self.assertNotIn("verifier", url)
        for path, host in (("/bad?state=s&code=c", "host"), ("/?state=s&code=c", "other"),
                           ("/?state=x&code=c", "host"), ("/?state=s&state=s&code=c", "host")):
            self.assertIsNone(auth.callback(path, host, "host", "s"))
        self.assertEqual(auth.callback("/?state=s&code=c", "host", "host", "s"), "c")
        for path in ("/?state=s&error=denied", "/?state=s&code=a&code=b", "/?state=s"):
            with self.assertRaises(auth.Hold):
                auth.callback(path, "host", "host", "s")

    def test_credentials_and_token_policy(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "client.json"
            for data, result in (
                ({"installed": {"client_id": "x.apps.googleusercontent.com"}}, ("x.apps.googleusercontent.com", "")),
                ({"installed": {"client_id": "x.apps.googleusercontent.com", "client_secret": "synthetic"}}, ("x.apps.googleusercontent.com", "synthetic")),
                ({"installed": {"client_id": "wrong"}}, "DESKTOP_CLIENT_REQUIRED"),
                ({"installed": {"client_id": "x.apps.googleusercontent.com", "client_secret": 1}}, "CLIENT_FORMAT"),
            ):
                path.write_text(json.dumps(data))
                if isinstance(result, tuple):
                    self.assertEqual(auth.credentials(path), result)
                else:
                    with self.assertRaisesRegex(auth.Hold, result):
                        auth.credentials(path)
            path.write_bytes(b"x" * (auth.LIMIT + 1))
            with self.assertRaisesRegex(auth.Hold, "CLIENT_SIZE"):
                auth.credentials(path)
        token = {"token_type": "Bearer", "scope": " ".join(auth.SCOPES), "access_token": "synthetic.token"}
        self.assertEqual(auth.validated_token(token), b"synthetic.token")
        for change in ({"token_type": "other"}, {"access_token": "bad\n"}, {"access_token": 1},
                       {"scope": ""}, {"scope": token["scope"] + " extra.writeonly"}):
            with self.assertRaises(auth.Hold):
                auth.validated_token(token | change)

    def test_exchange_no_redirect_and_size(self):
        with self.assertRaisesRegex(auth.Hold, "TOKEN_REDIRECT"):
            auth.NoRedirect().redirect_request(None, None, 302, "", {}, "https://example.invalid")
        response = Mock()
        response.__enter__ = Mock(return_value=response)
        response.__exit__ = Mock(return_value=False)
        opener = Mock()
        opener.open.return_value = response
        data = {"token_type": "Bearer", "scope": " ".join(auth.SCOPES), "access_token": "synthetic"}
        with patch.object(auth.urllib.request, "build_opener", return_value=opener):
            response.read.return_value = json.dumps(data).encode()
            self.assertEqual(auth.exchange("id", "secret", "code", "redirect", "verifier"), b"synthetic")
            request = opener.open.call_args.args[0]
            self.assertEqual(request.full_url, auth.TOKEN)
            self.assertEqual(urllib.parse.parse_qs(request.data.decode())["code_verifier"], ["verifier"])
            response.read.return_value = b"x" * (auth.LIMIT + 1)
            with self.assertRaisesRegex(auth.Hold, "TOKEN_RESPONSE_SIZE"):
                auth.exchange("id", "", "code", "redirect", "verifier")

    def test_real_loopback_without_external_browser(self):
        threads = []

        def browser(url):
            query = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query)
            target = query["redirect_uri"][0] + "?state=s&code=synthetic"
            def request_callback():
                with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(target, timeout=5) as response:
                    response.read()
            thread = threading.Thread(target=request_callback)
            thread.start()
            threads.append(thread)
            return True

        with patch.object(auth.webbrowser, "open", side_effect=browser):
            self.assertEqual(auth.obtain_code("id", "verifier", "s")[0], "synthetic")
        for thread in threads:
            thread.join(5)
            self.assertFalse(thread.is_alive())
        with patch.object(auth.webbrowser, "open", return_value=False):
            with self.assertRaisesRegex(auth.Hold, "SYSTEM_BROWSER_UNAVAILABLE"):
                auth.obtain_code("id", "verifier", "s")

    def test_launch_and_safe_errors(self):
        with tempfile.TemporaryDirectory() as directory:
            app = pathlib.Path(directory) / "sablehealth"
            with self.assertRaisesRegex(auth.Hold, "NATIVE_BINARY_REQUIRED"):
                auth.launch(app, app)
            app.touch()
            with patch.object(auth, "credentials", return_value=("id", "")), \
                    patch.object(auth, "obtain_code", return_value=("code", "redirect")), \
                    patch.object(auth, "exchange", return_value=b"synthetic"), \
                    patch.object(auth.subprocess, "run", return_value=Mock(returncode=0)) as run, \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(auth.launch(app, app), 0)
                self.assertEqual(run.call_args.args[0], [str(app.resolve()), "--google-health-session"])
                self.assertEqual(run.call_args.kwargs["input"], b"synthetic")
            with patch("sys.argv", ["tool", "--client", str(app), "--app", str(app)]):
                for err in (auth.Hold("CLIENT_FORMAT"), ValueError("private")):
                    with patch.object(auth, "launch", side_effect=err), contextlib.redirect_stdout(io.StringIO()) as output:
                        self.assertEqual(auth.main(), 2)
                        self.assertNotIn("private", output.getvalue())


if __name__ == "__main__":
    unittest.main()
