"""Offline session selection, failure handling and cookie isolation checks."""
import contextlib
import http.cookiejar
import importlib.util
import io
from pathlib import Path
from types import SimpleNamespace
import unittest

spec = importlib.util.spec_from_file_location("instagram", Path(__file__).with_name("saves-instagram.py"))
instagram = importlib.util.module_from_spec(spec)
spec.loader.exec_module(instagram)


def cookie(name, value, domain=".instagram.com", expires=None):
    return http.cookiejar.Cookie(0, name, value, None, False, domain, True, True,
                                 "/", True, True, expires, False, None, None, {})


def account(uid):
    return [cookie("sessionid", uid + "%3Asecret"), cookie("ds_user_id", uid)]


class InstagramTest(unittest.TestCase):
    def test_sessions(self):
        cases = [
            (account("1"), account("2"), ["Surfer", "Vivaldi"]),
            (account("1"), account("1"), ["Surfer"]),
            ([], account("2"), ["Vivaldi"]),
            (account("1"), [], ["Surfer"]),
            ([], [], []),
            ([cookie("sessionid", "1:secret")], account("1"), ["Surfer"]),
            ([cookie("sessionid", "1:secret", expires=1)], account("2"), ["Vivaldi"]),
        ]
        for surfer, vivaldi, expected in cases:
            with self.subTest(expected=expected), contextlib.redirect_stdout(io.StringIO()):
                result = list(instagram.sessions(lambda spec: surfer if spec[0] == "chromium" else vivaldi))
                self.assertEqual([name for name, _ in result], expected)

    def test_browser_failure_does_not_block_other_account(self):
        def load(spec):
            if spec[0] == "chromium":
                raise OSError("private value")
            return account("2")
        error = io.StringIO()
        with contextlib.redirect_stderr(error):
            self.assertEqual([n for n, _ in instagram.sessions(load)], ["Vivaldi"])
        self.assertNotIn("private value", error.getvalue())

    def test_fetch_isolation_and_partial_failure(self):
        paths = []
        def run(args):
            path = Path(args[args.index("--cookies") + 1])
            paths.append(path)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(path.parent.stat().st_mode & 0o777, 0o700)
            self.assertNotIn("unrelated", path.read_text())
            self.assertIn("sessionid", path.read_text())
            self.assertIn("cookies-update=false", args)
            return SimpleNamespace(returncode=1 if len(paths) == 1 else 0)
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = instagram.fetch("config.json", ["https://www.instagram.com/x/saved/"],
                lambda spec: account("1" if spec[0] == "chromium" else "2") +
                [cookie("unrelated", "secret", ".example.com")], run)
        self.assertEqual(result, 1)
        self.assertEqual(len(paths), 2)
        self.assertTrue(all(not p.parent.exists() for p in paths))

    def test_no_login_fails(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(instagram.fetch("config", [], lambda _: [],
                lambda _: self.fail("must not fetch without a login")), 1)


if __name__ == "__main__":
    unittest.main()
