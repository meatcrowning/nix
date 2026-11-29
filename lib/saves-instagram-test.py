"""Offline pinned-account selection and cookie isolation checks."""
import contextlib
import http.cookiejar
import importlib.util
import io
import os
import tempfile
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
    def test_only_pinned_browser_is_read(self):
        calls = []
        def load(spec):
            calls.append(spec)
            return account("1")
        result = list(instagram.sessions(load, "instagram", {"browser": "vivaldi", "id": "1"}))
        self.assertEqual([name for name, _ in result], ["vivaldi"])
        self.assertEqual(calls, [["vivaldi"]])

    def test_wrong_account_and_expired_login_are_rejected(self):
        for cookies in (account("2"), [], [cookie("sessionid", "1:secret", expires=1)]):
            with self.subTest(cookies=len(cookies)), self.assertRaises(ValueError):
                list(instagram.sessions(lambda _: cookies, "instagram", {"browser": "vivaldi", "id": "1"}))

    def test_twitter_account(self):
        cookies = [cookie("auth_token", "secret", ".x.com"), cookie("twid", "u%3D12", ".x.com")]
        result = list(instagram.sessions(lambda _: cookies, "twitter", {"browser": "surfer", "id": "12"}))
        self.assertEqual(len(result), 1)
        with self.assertRaises(ValueError):
            list(instagram.sessions(lambda _: cookies, "twitter", {"browser": "surfer", "id": "13"}))

    def test_fetch_isolation_and_failure(self):
        paths = []
        def run(args):
            path = Path(args[args.index("--cookies") + 1])
            paths.append(path)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(path.parent.stat().st_mode & 0o777, 0o700)
            self.assertNotIn("unrelated", path.read_text())
            self.assertIn("sessionid", path.read_text())
            self.assertIn("cookies-update=false", args)
            return SimpleNamespace(returncode=7)
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = instagram.fetch("config.json", ["https://www.instagram.com/x/saved/"],
                lambda _: account("1") + [cookie("unrelated", "secret", ".example.com")], run,
                {"instagram": {"browser": "vivaldi", "id": "1"}})
        self.assertEqual(result, 7)
        self.assertEqual(len(paths), 1)
        self.assertTrue(all(not p.parent.exists() for p in paths))

    def test_account_posts_use_pinned_login_and_keep_pagination(self):
        args = ["--range", "25-48", "https://www.instagram.com/example/posts/"]
        calls = []
        def run(command):
            self.assertEqual(command[-3:], args)
            self.assertEqual(command[2], "gallery-dl-following.json")
            jar = Path(command[command.index("--cookies") + 1]).read_text()
            self.assertIn("sessionid", jar)
            return SimpleNamespace(returncode=0)
        def load(browser):
            calls.append(browser)
            return account("1")
        with contextlib.redirect_stdout(io.StringIO()):
            result = instagram.fetch("gallery-dl-following.json", args, load, run,
                {"instagram": {"browser": "vivaldi", "id": "1"}})
        self.assertEqual(result, 0)
        self.assertEqual(calls, [["vivaldi"]])

    def test_refresh_preserves_import_time_and_batches_new_posts(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.chdir(directory):
            records = Path("data/instagram/_posts")
            records.mkdir(parents=True)
            old = records / "old.json"
            old.write_text("{}")
            os.utime(old, ns=(123000000000, 123000000000))
            def run(_):
                old.write_text('{"updated":true}')
                (records / "new1.json").write_text("{}")
                (records / "new2.json").write_text("{}")
                return SimpleNamespace(returncode=1)
            with contextlib.redirect_stdout(io.StringIO()):
                result = instagram.fetch("config", ["https://www.instagram.com/x/saved/"],
                    lambda _: account("1"), run,
                    {"instagram": {"browser": "vivaldi", "id": "1"}})
            self.assertEqual(result, 1)
            self.assertEqual(old.stat().st_mtime_ns, 123000000000)
            self.assertEqual((records / "new1.json").stat().st_mtime_ns,
                             (records / "new2.json").stat().st_mtime_ns)
            self.assertGreater((records / "new1.json").stat().st_mtime_ns, 123000000000)

    def test_no_login_fails_without_fetch(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(instagram.fetch("config", ["https://www.instagram.com/x/saved/"], lambda _: [],
                lambda _: self.fail("must not fetch without matching login"),
                {"instagram": {"browser": "vivaldi", "id": "1"}}), 1)


if __name__ == "__main__":
    unittest.main()
